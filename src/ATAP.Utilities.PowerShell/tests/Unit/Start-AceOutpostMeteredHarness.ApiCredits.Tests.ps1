# Sprint 0017 Task 17.84: an API-credit session from start to end. No Codex, no OpenAI, no real key.
#
# Codex is played by a PowerShell script that reads the gateway address from its command line, as
# Codex would. AceOutpost, and OpenAI behind it, are played by a listener on 127.0.0.1.

#Requires -Module @{ ModuleName = 'Pester'; ModuleVersion = '6.2.0' }

BeforeAll {
  # The profile imports the installed module, whose C# types would then be used instead of ours. This
  # copy of the unit has its own namespace.
  $script:unit = Join-Path $TestDrive 'unit'
  foreach ($folder in 'public', 'private', 'lib') {
    $null = New-Item -ItemType Directory -Path (Join-Path $script:unit $folder) -Force
    foreach ($file in Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot "..\..\$folder") -Filter '*AceOutpost*.ps1') {
      (Get-Content -LiteralPath $file.FullName -Raw) `
        -replace 'namespace ATAP\.Utilities\.PowerShell', 'namespace ATAP.Utilities.PowerShell.ApiCreditTests' `
        -replace 'ATAP\.Utilities\.PowerShell\.AceOutpost', 'ATAP.Utilities.PowerShell.ApiCreditTests.AceOutpost' |
        Set-Content -LiteralPath (Join-Path $script:unit "$folder\$($file.Name)") -NoNewline
    }
  }
  . (Join-Path $script:unit 'public\Resolve-AceOutpostInterceptionEnvironment.ps1')
  . (Join-Path $script:unit 'public\Start-AceOutpostMeteredHarness.ps1')
  foreach ($name in 'Test-AceOutpostProxyListener', 'Set-AceOutpostCredentialFreeProxyEnvironment', 'Set-AceOutpostCodexProviderEnvironment',
    'Resolve-AceOutpostCodexApiBinding', 'Resolve-AceOutpostCodexApiSettings', 'Get-AceOutpostCodexApiArguments', 'Import-AceOutpostCodexApiGatewayType') {
    . (Join-Path $script:unit "private\$name.ps1")
  }
  if (Get-Module -ListAvailable -Name PSFramework) { Import-Module PSFramework -ErrorAction SilentlyContinue }
  $script:realArguments = ${function:Get-AceOutpostCodexApiArguments}
  $script:realSettings = ${function:Resolve-AceOutpostCodexApiSettings}
  function Get-SecretATAP { param([string]$SecretName) }

  Add-Type -TypeDefinition @'
using System;
using System.Collections.Concurrent;
using System.IO;
using System.Net;
using System.Net.Security;
using System.Net.Sockets;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using System.Threading.Tasks;
namespace AceOutpostApiCreditTests
{
    // Answers every CONNECT, and one request for api.openai.com on each connection.
    public sealed class StandIn : IDisposable
    {
        private readonly TcpListener listener;
        private readonly X509Certificate2 certificate;
        public readonly ConcurrentQueue<string> Connects = new ConcurrentQueue<string>();
        public readonly ConcurrentQueue<string> Requests = new ConcurrentQueue<string>();
        public string Organization = "org-header-made-up";
        public StandIn(int port, X509Certificate2 certificate)
        {
            this.certificate = certificate;
            listener = new TcpListener(IPAddress.Loopback, port);
            listener.Start();
            _ = Task.Run(async () => { while (true) { TcpClient c; try { c = await listener.AcceptTcpClientAsync(); } catch { return; } _ = Task.Run(() => Handle(c)); } });
        }
        private void Handle(TcpClient client)
        {
            using (client)
            {
                try
                {
                    Stream plain = client.GetStream();
                    string connect = Head(plain);
                    Connects.Enqueue(connect);
                    plain.Write(Encoding.ASCII.GetBytes("HTTP/1.1 200 Connection Established\r\n\r\n"));
                    if (!connect.StartsWith("CONNECT api.openai.com:443 ")) return;
                    using (SslStream tls = new SslStream(plain))
                    {
                        tls.AuthenticateAsServer(certificate);
                        string head = Head(tls);
                        int length = 0;
                        foreach (string line in head.Split("\r\n")) if (line.StartsWith("Content-Length:", StringComparison.OrdinalIgnoreCase)) length = int.Parse(line.Substring(15));
                        byte[] body = new byte[length];
                        tls.ReadExactly(body);
                        Requests.Enqueue(head + Encoding.UTF8.GetString(body));
                        tls.Write(Encoding.ASCII.GetBytes("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nx-request-id: req_" + Requests.Count + "\r\nopenai-organization: " + Organization + "\r\nContent-Length: 11\r\n\r\ndata: one\n\n"));
                        tls.Flush();
                        tls.ReadByte();
                    }
                }
                catch { }
            }
        }
        private static string Head(Stream stream)
        {
            StringBuilder text = new StringBuilder();
            while (true)
            {
                int value = stream.ReadByte();
                if (value < 0) throw new EndOfStreamException();
                text.Append((char)value);
                if (value == 10 && text.Length >= 4 && text.ToString(text.Length - 4, 4) == "\r\n\r\n") return text.ToString();
            }
        }
        public void Dispose() { listener.Stop(); }
    }
}
'@

  # Test certificates: a root, and api.openai.com below it. They are trusted by nothing else.
  function New-TestRequest([string]$Name) {
    $rsa = [System.Security.Cryptography.RSA]::Create(2048)
    [pscustomobject]@{ Rsa = $rsa; Request = [System.Security.Cryptography.X509Certificates.CertificateRequest]::new("CN=$Name", $rsa, 'SHA256', [System.Security.Cryptography.RSASignaturePadding]::Pkcs1) }
  }
  $authority = (New-TestRequest 'Test Interception Root').Request
  $authority.CertificateExtensions.Add([System.Security.Cryptography.X509Certificates.X509BasicConstraintsExtension]::new($true, $false, 0, $true))
  $script:rootCertificate = $authority.CreateSelfSigned([DateTimeOffset]::UtcNow.AddHours(-1), [DateTimeOffset]::UtcNow.AddHours(4))
  $server = New-TestRequest 'api.openai.com'
  $names = [System.Security.Cryptography.X509Certificates.SubjectAlternativeNameBuilder]::new()
  $names.AddDnsName('api.openai.com')
  $server.Request.CertificateExtensions.Add($names.Build())
  $issued = $server.Request.Create($script:rootCertificate, [DateTimeOffset]::UtcNow.AddMinutes(-30), [DateTimeOffset]::UtcNow.AddHours(2), [guid]::NewGuid().ToByteArray())
  $script:serverCertificate = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new(
    [System.Security.Cryptography.X509Certificates.RSACertificateExtensions]::CopyWithPrivateKey($issued, $server.Rsa).Export('Pfx'))
  $script:rootPem = Join-Path $TestDrive 'root.pem'
  Set-Content -LiteralPath $script:rootPem -Value $script:rootCertificate.ExportCertificatePem() -NoNewline

  $script:key = 'made-up-openai-key-7d1f'
  $script:keySha256 = [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData([Text.Encoding]::ASCII.GetBytes($script:key)))
  $script:pwshPath = (Get-Process -Id $PID).Path

  function New-TestBinding([hashtable]$With = @{}, [string[]]$Without = @()) {
    $binding = [ordered]@{
      schemaVersion = 1; endpoint = 'https://api.openai.com/v1/responses'; organizationId = 'org-MadeUp1'; organizationHeader = $null
      projectId = 'proj_MadeUp1'; keyId = 'key_MadeUp1'; keySha256 = $script:keySha256; monthlyLimitUsd = 1; allowedModels = @('model-a')
      allowedServiceTiers = @('default'); allowedHostedTools = @()
    }
    foreach ($name in $With.Keys) { $binding[$name] = $With[$name] }
    foreach ($name in $Without) { $binding.Remove($name) }
    $path = Join-Path $TestDrive ([guid]::NewGuid().ToString('N') + '.json')
    ConvertTo-Json -InputObject $binding -Depth 4 | Set-Content -LiteralPath $path
    $path
  }

  # The stand-in for Codex. It writes no environment value, only names and whether a secret is there.
  $script:codexPath = Join-Path $TestDrive 'stand-in-codex.ps1'
  Set-Content -LiteralPath $script:codexPath -Value @'
$out = $env:STANDIN_OUT
$base = ([string]($args -match 'base_url=')) -replace '^.*base_url="(.*)"$', '$1'
$body = '{"model":"model-a","store":false,"stream":true,"input":[]}'
function Send-Model([string]$Address) {
  $handler = [System.Net.Http.HttpClientHandler]::new(); $handler.UseProxy = $false
  $client = [System.Net.Http.HttpClient]::new($handler)
  if ($env:STANDIN_MODE -eq 'RefusedTool') { $client.DefaultRequestHeaders.Add('X-Made-Up', 'made-up-value') }
  try {
    $answer = $client.PostAsync("$Address/responses", [System.Net.Http.StringContent]::new($body, [Text.Encoding]::UTF8, 'application/json')).GetAwaiter().GetResult()
    "$([int]$answer.StatusCode) $($answer.Content.ReadAsStringAsync().GetAwaiter().GetResult().Trim())"
  } catch { 'no answer' }
}
if ($env:STANDIN_CHILD) { Set-Content -LiteralPath $out -Value (Send-Model $env:STANDIN_CHILD); exit 0 }
$record = [ordered]@{ Arguments = @($args); Names = @(Get-ChildItem Env: | ForEach-Object Name); Base = $base; Answers = @(); Connects = [ordered]@{}; NodeProxy = $env:NODE_USE_ENV_PROXY }
$record.SecretInEnvironment = @(Get-ChildItem Env: | Where-Object { $_.Value -match 'made-up-openai-key|test-secret|made-up-vault-token' }).Count
if ($env:STANDIN_MODE -ne 'NoModelRequest') { foreach ($n in 1..2) { $record.Answers += Send-Model $base } }
if ($env:STANDIN_BODY) { $body = $env:STANDIN_BODY; $record.Answers += Send-Model $base }
if ($env:STANDIN_MODE -eq 'RefusedTool') { $body = '{"model":"model-a","store":false,"stream":true,"input":[],"tools":[{"type":"web_search"}]}'; $record.Answers += Send-Model $base }
foreach ($address in 'chatgpt.com', 'ab.chatgpt.com', 'api.openai.com', 'eu.api.openai.com', 'auth.openai.com', 'api.github.com', 'raw.githubusercontent.com', 'example.test') {
  $client = [System.Net.Sockets.TcpClient]::new('127.0.0.1', ([uri]$env:HTTPS_PROXY).Port)
  $stream = $client.GetStream()
  $stream.Write([Text.Encoding]::ASCII.GetBytes("CONNECT ${address}:443 HTTP/1.1`r`nHost: $address`r`n`r`n"))
  $record.Connects[$address] = ([System.IO.StreamReader]::new($stream).ReadLine() -split ' ')[1]
  $client.Dispose()
}
if ($env:STANDIN_MODE -eq 'Child') {
  $env:STANDIN_CHILD = $base; $env:STANDIN_OUT = "$out.child"
  & (Get-Process -Id $PID).Path -NonInteractive -File $PSCommandPath | Out-Null
  $record.Child = Get-Content -LiteralPath "$out.child" -Raw
}
$record | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $out
exit 5
'@

  function Invoke-TestSession([hashtable]$With = @{}, [string]$Mode = '', [string[]]$Arguments = @('exec', '--', 'a prompt')) {
    $script:out = Join-Path $TestDrive ([guid]::NewGuid().ToString('N') + '.out')
    $parameters = @{
      Client = 'Codex'; LaunchMode = 'Wait'; CredentialBridge = $true; ApiCredits = $true; Environment = 'QA'; CodexApiBindingPath = $script:bindingPath
      HarnessPath = $script:pwshPath; WorkingDirectory = $TestDrive; ArgumentList = $Arguments; Confirm = $false
    }
    foreach ($name in $With.Keys) { if ($null -eq $With[$name]) { $parameters.Remove($name) } else { $parameters[$name] = $With[$name] } }
    $inherited = @{ STANDIN_OUT = $script:out; STANDIN_MODE = $Mode; BWS_ACCESS_TOKEN = 'made-up-vault-token'; OPENAI_API_KEY = 'made-up-openai-key-inherited'; OPENAI_BASE_URL = 'http://wrong.test' }
    $before = @{}
    foreach ($name in $inherited.Keys) { $before[$name] = [Environment]::GetEnvironmentVariable($name); [Environment]::SetEnvironmentVariable($name, $inherited[$name]) }
    try { Start-AceOutpostMeteredHarness @parameters } finally { foreach ($name in $before.Keys) { [Environment]::SetEnvironmentVariable($name, $before[$name]) } }
  }
}

AfterAll {
  $script:serverCertificate.Dispose()
  $script:rootCertificate.Dispose()
}

Describe 'Start-AceOutpostMeteredHarness -ApiCredits' -Tag 'Unit' {
  BeforeEach {
    # ProxyPort accepts 50000 to 50099 only. Real tiers and other test files use some of them.
    $script:standIn = $null
    foreach ($candidate in 50020..50099 | Get-Random -Shuffle) {
      try { $script:standIn = [AceOutpostApiCreditTests.StandIn]::new($candidate, $script:serverCertificate); $script:port = $candidate; break } catch { }
    }
    if ($null -eq $script:standIn) { throw 'No bindable loopback port in 50020-50099.' }
    $script:bindingPath = New-TestBinding
    $script:secrets = [System.Collections.Generic.List[string]]::new()
    $script:keyAnswer = $script:key
    Mock Get-Acl { $s = [System.Security.AccessControl.FileSecurity]::new(); $s.SetSecurityDescriptorSddlForm('O:BAG:BAD:PAI(A;;FA;;;SY)(A;;FA;;;BA)(A;;0x1200a9;;;BU)'); $s }
    Mock Resolve-AceOutpostInterceptionEnvironment {
      [pscustomobject]@{ Environment = 'QA'; ProxyPort = $script:port; RootPemPath = $script:rootPem; MapPath = 'made-up-map'
        RootCertificateSha256 = [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($script:rootCertificate.RawData)); EnvironmentMapSha256 = 'A' * 64; RootPemSha256 = 'B' * 64 }
    }
    Mock Get-SecretATAP {
      $script:secrets.Add($SecretName)
      if ($SecretName -eq 'OpenAI.Codex.API.Key') { $script:keyAnswer } else { 'test-user:test-secret' }
    }
    # Both mocks run the real function. One approves pwsh.exe, the other puts the script before the arguments.
    Mock Resolve-AceOutpostCodexApiSettings {
      & $script:realSettings -HarnessPath $HarnessPath -WorkingDirectory $WorkingDirectory -CodexHome $TestDrive -SystemDirectory (Join-Path $TestDrive 'none') -ApprovedSha256 (Get-FileHash -LiteralPath $script:pwshPath).Hash
    }
    Mock Get-AceOutpostCodexApiArguments {
      '-NonInteractive'; '-File'; $script:codexPath
      & $script:realArguments -GatewayPort $GatewayPort -ContextWindow $ContextWindow -Model $Model -ArgumentList $ArgumentList
    }
  }

  AfterEach { if ($null -ne $script:standIn) { $script:standIn.Dispose() } }

  Context 'A session' {
    It 'pays for the requests of the started process only, without giving it a secret' {
      $result = Invoke-TestSession -Mode Child
      $result.StandardError | Should -BeNullOrEmpty
      $result.ExitCode | Should -Be 5
      $seen = Get-Content -LiteralPath $script:out -Raw | ConvertFrom-Json

      $seen.Answers | Should -Be @('200 data: one', '200 data: one')
      $seen.Child | Should -Not -BeLike '200*'
      $script:standIn.Requests.Count | Should -Be 2
      foreach ($request in $script:standIn.Requests) {
        $request | Should -MatchExactly "(?m)^Authorization: Bearer $($script:key)\r$"
        $request | Should -Match '(?m)^OpenAI-Project: proj_MadeUp1\r$'
      }

      $seen.SecretInEnvironment | Should -Be 0
      $seen.NodeProxy | Should -BeExactly '1'
      $seen.Names | Should -Not -Contain 'BWS_ACCESS_TOKEN'
      $seen.Names | Should -Not -Contain 'OPENAI_BASE_URL'
      $seen.Arguments[0] | Should -BeExactly 'exec'
      $seen.Arguments[-2, -1] | Should -BeExactly @('--', 'a prompt')
      $seen.Arguments | Should -Contain 'model_context_window=272000'
      $seen.Arguments | Should -Contain 'model="model-a"'
      $seen.Arguments -join ' ' | Should -Not -Match $script:key

      $api = $result.CodexApi
      $seen.Base | Should -BeExactly $api.GatewayEndpoint
      $api.Status | Should -BeExactly 'RouteExercised'
      $api.BillingProof | Should -BeExactly 'NotEvaluated'
      $api.ProviderKeySecretName, $api.KeyId, $api.OrganizationId, $api.ProjectId, $api.MonthlyLimitUsd |
        Should -Be @('OpenAI.Codex.API.Key', 'key_MadeUp1', 'org-MadeUp1', 'proj_MadeUp1', 1)
      $api.BindingSha256 | Should -Be (Get-FileHash -LiteralPath $script:bindingPath).Hash
      $api.HarnessSha256 | Should -Be (Get-FileHash -LiteralPath $script:pwshPath).Hash
      $api.ForwardedRequestCount, $api.AnsweredRequestCount, $api.RefusedRequestCount, $api.RefusedConnectionCount | Should -Be @(2, 2, 0, 1)
      $api.Refusals.Values | Should -Be 1
      $api.FirstRequestId, $api.LastRequestId, $api.ObservedOrganization | Should -Be @('req_1', 'req_2', 'org-header-made-up')
      $api.ServiceTiers['(absent)'] | Should -Be 2
      $api.ToolTypes.Count, $api.RefusedValues.Count, $api.DroppedHeaders.Count | Should -Be @(0, 0, 0)
      $api.RemovedVariableNames | Should -Contain 'OPENAI_BASE_URL'
      $result.MeteredTrafficObserved | Should -BeTrue
      $result.ProviderApiKeyInjected | Should -BeFalse
      $result | ConvertTo-Json -Depth 5 | Should -Not -Match "$($script:key)|test-secret|made-up-vault-token"
      { [System.Net.Sockets.TcpClient]::new('127.0.0.1', ([uri]$api.GatewayEndpoint).Port) } | Should -Throw
      $script:secrets | Should -Be @('proxyCredential.Ace.AceOutpost.codex', 'OpenAI.Codex.API.Key')
    }

    It 'refuses other ways to OpenAI and lets chatgpt.com and ordinary addresses through' {
      $result = Invoke-TestSession
      $seen = Get-Content -LiteralPath $script:out -Raw | ConvertFrom-Json
      $seen.Connects.'chatgpt.com' | Should -Be 200
      $seen.Connects.'example.test' | Should -Be 200
      $refused = 'ab.chatgpt.com', 'api.openai.com', 'eu.api.openai.com', 'auth.openai.com', 'api.github.com', 'raw.githubusercontent.com'
      foreach ($address in $refused) { $seen.Connects.$address | Should -Be 403 -Because $address }
      $result.CodexApi.RefusedHosts.Keys | Should -Be @('.api.openai.com', '.chatgpt.com', 'api.github.com', 'api.openai.com', 'auth.openai.com', 'raw.githubusercontent.com')
      @($script:standIn.Connects | ForEach-Object { ($_ -split ' ')[1] } | Sort-Object -Unique) | Should -Be @('api.openai.com:443', 'chatgpt.com:443', 'example.test:443')
    }

    It 'records what the gateway refused or left out' {
      $api = (Invoke-TestSession -Mode RefusedTool).CodexApi
      $api.ForwardedRequestCount, $api.RefusedRequestCount | Should -Be @(2, 1)
      $api.ToolTypes['web_search'] | Should -Be 1
      $api.RefusedValues['ToolRefused: web_search'] | Should -Be 1
      $api.DroppedHeaders.Keys | Should -Contain 'X-Made-Up'
      $api | ConvertTo-Json -Depth 5 | Should -Not -Match 'made-up-value'
    }

    It 'starts Codex with the first allowed model and works without a key ID' {
      $script:bindingPath = New-TestBinding @{ allowedModels = @('model-b', 'model-a') } -Without 'keyId'
      $result = Invoke-TestSession
      $seen = Get-Content -LiteralPath $script:out -Raw | ConvertFrom-Json
      @($seen.Arguments -like 'model=*') | Should -BeExactly 'model="model-b"'
      $result.CodexApi.AnsweredRequestCount | Should -Be 2
      $result.CodexApi.KeyId | Should -BeNullOrEmpty
      $result.CodexApi.CloseReason | Should -BeIn 'ProcessExited', 'Disposed'
    }

    It 'lets the binding file decide the <Label>' -ForEach @(
      @{ Label = 'models'; Field = 'allowedModels'; Refusal = 'ModelRefused: model-a'
        Yes = '{"model":"model-b","store":false,"input":[]}'; No = '{"model":"model-a","store":false,"input":[]}' }
      @{ Label = 'tiers'; Field = 'allowedServiceTiers'; Refusal = 'ServiceTierRefused: priority'
        Yes = '{"model":"model-a","store":false,"input":[],"service_tier":"flex"}'; No = '{"model":"model-a","store":false,"input":[],"service_tier":"priority"}' }
      @{ Label = 'paid tools'; Field = 'allowedHostedTools'; Refusal = 'ToolRefused: image_generation'
        Yes = '{"model":"model-a","store":false,"input":[],"tools":[{"type":"web_search"}]}'; No = '{"model":"model-a","store":false,"input":[],"tools":[{"type":"image_generation"}]}' }
    ) {
      $allowed = @{ allowedModels = @('model-b'); allowedServiceTiers = @('default', 'flex'); allowedHostedTools = @('web_search') }
      $script:bindingPath = New-TestBinding @{ $Field = $allowed[$Field] }
      try {
        $env:STANDIN_BODY = $Yes
        $api = (Invoke-TestSession -Mode NoModelRequest).CodexApi
        $api.ForwardedRequestCount, $api.RefusedRequestCount | Should -Be @(1, 0)
        $env:STANDIN_BODY = $No
        $api = (Invoke-TestSession -Mode NoModelRequest).CodexApi
        $api.ForwardedRequestCount, $api.RefusedRequestCount | Should -Be @(0, 1)
        $api.RefusedValues.Keys | Should -BeExactly $Refusal
        $script:standIn.Requests.Count | Should -Be 1
      } finally { $env:STANDIN_BODY = $null }
    }

    It 'gives the request counts to the caller when the session fails after a request' {
      # The result cannot be built, because the refused hosts are read after Codex has ended.
      Mock Write-PSFMessage {}
      $failure = $null
      $text = (${function:Start-AceOutpostMeteredHarness}).ToString().Replace('$bridge.RefusedHostCounts', '$(throw ''made-up failure'')')
      $before = ${function:Start-AceOutpostMeteredHarness}
      try {
        Set-Item -LiteralPath Function:Start-AceOutpostMeteredHarness -Value ([scriptblock]::Create($text))
        Invoke-TestSession
      } catch { $failure = $_ } finally { Set-Item -LiteralPath Function:Start-AceOutpostMeteredHarness -Value $before }
      $failure.Exception.Message | Should -BeLike '*made-up failure*'
      $counts = $failure.Exception.Data['CodexApiCounts']
      $counts.ForwardedRequestCount, $counts.AnsweredRequestCount, $counts.FirstRequestId, $counts.LastRequestId | Should -Be @(2, 2, 'req_1', 'req_2')
    }

    It 'gives the caller a count of 0 when the key is refused before Codex starts' {
      $script:keyAnswer = 'made-up-openai-key-other'
      $failure = $null
      try { Invoke-TestSession } catch { $failure = $_ }
      $failure.Exception.Data['CodexApiCounts'].ForwardedRequestCount | Should -Be 0
      $failure.Exception.Message | Should -Not -Match 'made-up-openai-key'
      Test-Path -LiteralPath $script:out | Should -BeFalse
    }

    It 'does not call a session metered when no request used the gateway' {
      $result = Invoke-TestSession -Mode NoModelRequest
      $result.CodexApi.Status | Should -BeExactly 'RouteNotExercised'
      $result.BridgeAcceptedConnectionCount | Should -BeGreaterThan 0
      $result.MeteredTrafficObserved | Should -BeFalse
    }

    It 'marks the session as failed when another organization answers' {
      $script:bindingPath = New-TestBinding @{ organizationHeader = 'expected-made-up' }
      $result = Invoke-TestSession
      $result.CodexApi.Status | Should -BeExactly 'Failed'
      $result.CodexApi.CloseReason | Should -BeExactly 'OrganizationMismatch'
      $script:standIn.Requests.Count | Should -Be 1
    }

    It 'says so when OpenAI does not answer' {
      Mock Resolve-AceOutpostInterceptionEnvironment {
        [pscustomobject]@{ Environment = 'QA'; ProxyPort = $script:port; RootPemPath = $script:rootPem; MapPath = 'made-up-map'
          RootCertificateSha256 = [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($script:rootCertificate.RawData)); EnvironmentMapSha256 = 'A' * 64; RootPemSha256 = 'B' * 64 }
      }
      $script:standIn.Dispose()
      Mock Test-AceOutpostProxyListener { $true }
      $result = Invoke-TestSession
      $result.CodexApi.Status | Should -BeIn 'NotAnswered', 'RouteNotExercised'
      $result.CodexApi.AnsweredRequestCount | Should -Be 0
    }

    It 'starts nothing and reads no OpenAI key with WhatIf' {
      $result = Invoke-TestSession @{ WhatIf = $true }
      $result.Started | Should -BeFalse
      $result.CodexApi | Should -BeNullOrEmpty
      $script:secrets | Should -Not -Contain 'OpenAI.Codex.API.Key'
    }
  }

  Context 'A refusal' {
    AfterEach { Test-Path -LiteralPath $script:out | Should -BeFalse -Because 'no process may start' }

    It 'comes before any secret when the binding file is missing' {
      $script:bindingPath = Join-Path $TestDrive 'missing.json'
      { Invoke-TestSession } | Should -Throw '*API credits are not set up on this computer*'
      $script:secrets.Count | Should -Be 0
      Should -Invoke Resolve-AceOutpostInterceptionEnvironment -Times 0 -Exactly
    }

    It 'uses the protected standard path when no path is given' {
      Mock Resolve-AceOutpostCodexApiBinding { throw "path: '$Path'" }
      { Invoke-TestSession @{ CodexApiBindingPath = $null } } | Should -Throw "path: ''"
      (Get-Command Resolve-AceOutpostCodexApiBinding -CommandType Function) | Should -Not -BeNullOrEmpty
    }

    It 'comes before any secret when the monthly limit is <Label>' -ForEach @(
      @{ Label = 'missing'; With = @{}; Without = 'monthlyLimitUsd' }, @{ Label = 'null'; With = @{ monthlyLimitUsd = $null }; Without = @() }, @{ Label = '0'; With = @{ monthlyLimitUsd = 0 }; Without = @() }
    ) {
      $script:bindingPath = New-TestBinding -With $With -Without $Without
      { Invoke-TestSession } | Should -Throw '*monthlyLimitUsd*'
      $script:secrets.Count | Should -Be 0
      Should -Invoke Resolve-AceOutpostInterceptionEnvironment -Times 0 -Exactly
    }

    It 'comes before any secret for <Label>' -ForEach @(
      @{ Label = 'another client'; With = @{ Client = 'ClaudeCode' }; Message = 'ApiCredits requires' }
      @{ Label = 'no credential bridge'; With = @{ CredentialBridge = $null }; Message = 'ApiCredits requires' }
      @{ Label = 'a legacy port'; With = @{ Environment = $null; ProxyPort = 50020 }; Message = 'ApiCredits requires' }
      @{ Label = 'a legacy state directory'; With = @{ Environment = $null; StateDirectory = 'C:\none' }; Message = 'ApiCredits requires' }
      @{ Label = 'another NO_PROXY'; With = @{ NoProxy = 'localhost' }; Message = 'ApiCredits cannot override' }
      @{ Label = 'a binding path without the switch'; With = @{ ApiCredits = $null }; Message = 'CodexApiBindingPath' }
      @{ Label = 'the old key parameter'; With = @{ ProviderApiKeySecretName = 'OpenAI.Codex.API.Key' }; Message = 'ProviderApiKeySecretName is turned off' }
      @{ Label = 'a detached session'; With = @{ LaunchMode = 'Detach' }; Message = '' }
    ) {
      { Invoke-TestSession $With } | Should -Throw "$Message*"
      $script:secrets.Count | Should -Be 0
    }

    It 'comes before any secret for an argument that changes the provider' {
      { Invoke-TestSession -Arguments 'exec', '-c', 'model_provider="openai"' } | Should -Throw '*cannot use the Codex option*'
      $script:secrets.Count | Should -Be 0
    }

    It 'comes before any secret for an untested program' {
      Mock Resolve-AceOutpostCodexApiSettings { & $script:realSettings -HarnessPath $HarnessPath -WorkingDirectory $WorkingDirectory }
      { Invoke-TestSession } | Should -Throw '*not the version tested*'
      $script:secrets.Count | Should -Be 0
    }

    It 'follows a key that the binding file does not name, without showing it' {
      $script:keyAnswer = 'another-made-up-key'
      $message = try { Invoke-TestSession } catch { "$_" }
      $message | Should -BeLike '*not the key that the binding file names*'
      $message | Should -Not -Match 'another-made-up-key'
      $script:standIn.Requests.Count | Should -Be 0
    }

    It 'does not show the text of a failing secret store' {
      Mock Get-SecretATAP { if ($SecretName -eq 'OpenAI.Codex.API.Key') { throw 'sensitive-text' } else { 'test-user:test-secret' } }
      $message = try { Invoke-TestSession } catch { "$_" }
      $message | Should -BeLike "*'OpenAI.Codex.API.Key' could not be resolved*"
      $message | Should -Not -Match 'sensitive-text'
    }

    It 'follows a binding file that changes during the start' {
      Mock Get-SecretATAP {
        $script:secrets.Add($SecretName)
        Set-Content -LiteralPath $script:bindingPath -Value ((Get-Content -LiteralPath $script:bindingPath -Raw) -replace '"monthlyLimitUsd": 1', '"monthlyLimitUsd": 900')
        'test-user:test-secret'
      }
      { Invoke-TestSession } | Should -Throw '*binding changed before process creation*'
      $script:secrets | Should -Not -Contain 'OpenAI.Codex.API.Key'
    }
  }

  It 'accepts a key given as a secure string' {
    $script:keyAnswer = ConvertTo-SecureString $script:key -AsPlainText -Force
    (Invoke-TestSession).CodexApi.AnsweredRequestCount | Should -Be 2
  }

  It 'stops Codex when the gateway cannot be bound to it' {
    # In a process of its own, because the gateway type is replaced by one whose binding fails.
    $script = Join-Path $TestDrive 'bind-failure.ps1'
    Set-Content -LiteralPath $script -Value @'
param([string]$Unit, [string]$Pem)
Import-Module PSFramework
Add-Type -TypeDefinition 'namespace ATAP.Utilities.PowerShell.ApiCreditTests { public sealed class AceOutpostCodexApiGateway : System.IDisposable {
  public AceOutpostCodexApiGateway(int a, string b, string c, string d, string e, string f, string g, string h, string i, string[] j, string[] k, string[] l) { }
  public int LocalPort => 1; public int ForwardedRequestCount => 0; public int AnsweredRequestCount => 0; public string LastRequestId => null;
  public void Start() { } public void Dispose() { System.Console.WriteLine("DISPOSED"); }
  public static int Id; public void BindToProcess(int id) { Id = id; throw new System.InvalidOperationException("made-up failure"); } } }'
. "$Unit\public\Start-AceOutpostMeteredHarness.ps1"
. "$Unit\private\Import-AceOutpostCodexApiGatewayType.ps1"
function Resolve-AceOutpostInterceptionEnvironment { [pscustomobject]@{ Environment = 'QA'; ProxyPort = 50021; RootPemPath = $Pem; MapPath = 'm'; RootCertificateSha256 = 'A'; EnvironmentMapSha256 = 'A'; RootPemSha256 = 'B' } }
function Test-AceOutpostProxyListener { $true }
function Get-SecretATAP { 'test-user:test-secret' }
function Resolve-AceOutpostCodexApiBinding { [pscustomobject]@{ Path = 'p'; BindingSha256 = 'C'; AllowedModels = [string[]]'m'; AllowedServiceTiers = [string[]]'default'; AllowedHostedTools = [string[]]@() } }
function Resolve-AceOutpostCodexApiSettings { [pscustomobject]@{ HarnessSha256 = 'D'; ContextWindow = 5 } }
function Get-AceOutpostCodexApiArguments { '-NonInteractive'; '-Command'; 'Start-Sleep 60' }
try { Start-AceOutpostMeteredHarness -Client Codex -ApiCredits -CredentialBridge -Environment QA -HarnessPath (Get-Process -Id $PID).Path -Confirm:$false } catch { "ERROR $_" }
Start-Sleep -Milliseconds 500
$id = [ATAP.Utilities.PowerShell.ApiCreditTests.AceOutpostCodexApiGateway]::Id
"STARTED $($id -gt 0) ALIVE $($null -ne (Get-Process -Id $id -ErrorAction SilentlyContinue))"
'@
    $lines = @(& $script:pwshPath -NonInteractive -File $script $script:unit $script:rootPem)
    ($lines -match '^ERROR') -join '' | Should -BeLike '*Codex was terminated*made-up failure*'
    $lines | Should -Contain 'DISPOSED'
    $lines | Should -Contain 'STARTED True ALIVE False'
  }

  It 'reads the request counts after the gateway has closed, also when the session fails' {
    # In a process of its own. The gateway type is replaced by one that counts one more request while it closes.
    $script = Join-Path $TestDrive 'late-count.ps1'
    Set-Content -LiteralPath $script -Value @'
param([string]$Unit, [string]$Pem)
Import-Module PSFramework
Add-Type -TypeDefinition 'namespace ATAP.Utilities.PowerShell.ApiCreditTests { public sealed class AceOutpostCodexApiGateway : System.IDisposable {
  public AceOutpostCodexApiGateway(int a, string b, string c, string d, string e, string f, string g, string h, string i, string[] j, string[] k, string[] l) { }
  public static bool Fail; int count = 1; public int LocalPort => 1; public int ForwardedRequestCount => count; public int AnsweredRequestCount => count; public string LastRequestId => "req_" + count;
  public void Start() { } public void Dispose() { count = 2; } public void BindToProcess(int id) { if (Fail) throw new System.InvalidOperationException("made-up failure"); } } }'
. "$Unit\public\Start-AceOutpostMeteredHarness.ps1"
. "$Unit\private\Import-AceOutpostCodexApiGatewayType.ps1"
function Resolve-AceOutpostInterceptionEnvironment { [pscustomobject]@{ Environment = 'QA'; ProxyPort = 50021; RootPemPath = $Pem; MapPath = 'm'; RootCertificateSha256 = 'A'; EnvironmentMapSha256 = 'A'; RootPemSha256 = 'B' } }
function Test-AceOutpostProxyListener { $true }
function Get-SecretATAP { 'test-user:test-secret' }
function Resolve-AceOutpostCodexApiBinding { [pscustomobject]@{ Path = 'p'; BindingSha256 = 'C'; AllowedModels = [string[]]'m'; AllowedServiceTiers = [string[]]'default'; AllowedHostedTools = [string[]]@() } }
function Resolve-AceOutpostCodexApiSettings { [pscustomobject]@{ HarnessSha256 = 'D'; ContextWindow = 5 } }
function Get-AceOutpostCodexApiArguments { '-NonInteractive'; '-Command'; 'Start-Sleep 1' }
$start = @{ Client = 'Codex'; ApiCredits = $true; CredentialBridge = $true; LaunchMode = 'Wait'; Environment = 'QA'; HarnessPath = (Get-Process -Id $PID).Path; Confirm = $false }
$api = (Start-AceOutpostMeteredHarness @start).CodexApi
"RESULT $($api.ForwardedRequestCount) $($api.AnsweredRequestCount) $($api.LastRequestId)"
[ATAP.Utilities.PowerShell.ApiCreditTests.AceOutpostCodexApiGateway]::Fail = $true
try { Start-AceOutpostMeteredHarness @start } catch { $c = $_.Exception.Data['CodexApiCounts']; "FAILED $($c.ForwardedRequestCount) $($c.AnsweredRequestCount) $($c.LastRequestId)" }
'@
    $lines = @(& $script:pwshPath -NonInteractive -File $script $script:unit $script:rootPem)
    $lines | Should -Contain 'RESULT 2 2 req_2'
    $lines | Should -Contain 'FAILED 2 2 req_2'
  }

  It 'refuses a proxy bridge type without the list of refused hosts' {
    $script = Join-Path $TestDrive 'older-type.ps1'
    Set-Content -LiteralPath $script -Value @'
param([string]$Unit)
Import-Module PSFramework
Add-Type -TypeDefinition 'namespace ATAP.Utilities.PowerShell.ApiCreditTests { public sealed class AceOutpostDesktopProxyBridge { } }'
. "$Unit\public\Start-AceOutpostMeteredHarness.ps1"
function Resolve-AceOutpostInterceptionEnvironment { [pscustomobject]@{ ProxyPort = 50021; RootPemPath = 'x' } }
function Resolve-AceOutpostCodexApiBinding { 'x' }
try { Start-AceOutpostMeteredHarness -Client Codex -ApiCredits -CredentialBridge -Environment QA -Confirm:$false } catch { "ERROR $_" }
'@
    (& $script:pwshPath -NonInteractive -File $script $script:unit) -join '' | Should -BeLike '*older proxy credential bridge*new PowerShell process*'
  }

  It 'still reads -a as ArgumentList' {
    $command = Get-Command Start-AceOutpostMeteredHarness
    $command.ResolveParameter('a').Name | Should -BeExactly 'ArgumentList'
    $command.ResolveParameter('ApiCredits').Name | Should -BeExactly 'ApiCredits'
  }

  It 'changes nothing in a subscription session' {
    Mock Resolve-AceOutpostCodexApiBinding { throw 'must not be called' }
    $result = Invoke-TestSession @{ ApiCredits = $null; CodexApiBindingPath = $null } -Mode NoModelRequest -Arguments '-NonInteractive', '-File', $script:codexPath, '-c', 'x'
    $result.ExitCode | Should -Be 5
    $result.PSObject.Properties.Name | Should -Not -Contain 'CodexApi'
    $seen = Get-Content -LiteralPath $script:out -Raw | ConvertFrom-Json
    $seen.Arguments | Should -Be @('-c', 'x')
    $seen.Names | Should -Contain 'BWS_ACCESS_TOKEN'
    $seen.Names | Should -Contain 'OPENAI_BASE_URL'
    $seen.Names | Should -Not -Contain 'OPENAI_API_KEY'
    foreach ($address in $seen.Connects.PSObject.Properties) { $address.Value | Should -Be 200 -Because $address.Name }
    $script:secrets | Should -Be @('proxyCredential.Ace.AceOutpost.codex')
    Should -Invoke Get-AceOutpostCodexApiArguments -Times 0 -Exactly
  }
}
