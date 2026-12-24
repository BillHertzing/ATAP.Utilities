BeforeAll {
  . (Join-Path $PSScriptRoot '..\..\public\Resolve-AceOutpostInterceptionEnvironment.ps1')
  . (Join-Path $PSScriptRoot '..\..\public\Start-AceOutpostMeteredHarness.ps1')
  if (Get-Module -ListAvailable -Name PSFramework) { Import-Module PSFramework -ErrorAction SilentlyContinue }
  $script:testCredential = 'bridge-user:bridge-secret-7f3c'
  function Get-SecretATAP { param([string]$SecretName) $script:testCredential }
  $script:stateDirectory = Join-Path $TestDrive 'state'
  $null = New-Item -ItemType Directory -Path $script:stateDirectory -Force
  Set-Content -LiteralPath (Join-Path $script:stateDirectory 'AceOutpost-Interception-Root.pem') -Value 'placeholder'
  $script:pwsh = (Get-Command pwsh.exe).Source

  # A fake AceOutpost listener on a free port in the launcher's allowed range. It records the first
  # request header each connection sends, so the test can see exactly what the bridge forwarded.
  function Start-FakeUpstream {
    # Windows may exclude parts of the range (Hyper-V dynamic exclusions), and production services
    # hold some ports, so scan the whole window the launcher accepts, as the main suite does.
    foreach ($candidate in 50020..50099) {
      $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, $candidate)
      try { $listener.Start(); return $listener } catch { $listener.Stop() }
    }
    throw 'No bindable loopback test port in 50020-50099.'
  }
  # Serves one connection on a .NET task (no PowerShell runspace involved) so it can answer while the
  # launcher blocks waiting for the harness: records the first request header and replies 403.
  if (-not ('AceOutpostTests.FakeUpstream' -as [type])) {
    Add-Type -TypeDefinition @'
using System; using System.Net.Sockets; using System.Text; using System.Threading.Tasks;
namespace AceOutpostTests {
  public static class FakeUpstream {
    public static Task<string> ServeOnce(TcpListener listener, int timeoutMilliseconds) {
      // The launcher's listener preflight connects and closes without sending anything, so skip
      // empty connections and serve the first one that carries a request header.
      return Task.Run(async () => {
        DateTime deadline = DateTime.UtcNow.AddMilliseconds(timeoutMilliseconds);
        while (DateTime.UtcNow < deadline) {
          Task<TcpClient> accept = listener.AcceptTcpClientAsync();
          int remaining = (int)Math.Max(1, (deadline - DateTime.UtcNow).TotalMilliseconds);
          if (await Task.WhenAny(accept, Task.Delay(remaining)) != accept) { return "<no connection>"; }
          using (TcpClient client = accept.Result) {
            NetworkStream stream = client.GetStream(); stream.ReadTimeout = 10000;
            var header = new System.Collections.Generic.List<byte>();
            try {
              while (header.Count < 16384) {
                int b = stream.ReadByte(); if (b < 0) { break; }
                header.Add((byte)b); int n = header.Count;
                if (n >= 4 && header[n - 4] == 13 && header[n - 3] == 10 && header[n - 2] == 13 && header[n - 1] == 10) { break; }
              }
            } catch (System.IO.IOException) { }
            if (header.Count == 0) { continue; }
            byte[] reply = Encoding.ASCII.GetBytes("HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\n\r\n");
            stream.Write(reply, 0, reply.Length); stream.Flush();
            await Task.Delay(300);
            return Encoding.ASCII.GetString(header.ToArray());
          }
        }
        return "<no request>";
      });
    }
  }
}
'@
  }
}

Describe 'Start-AceOutpostMeteredHarness -CredentialBridge' -Tag 'Unit' {
  It 'CredentialBridge_DetachMode_IsRefused' {
    { Start-AceOutpostMeteredHarness -Client Codex -LaunchMode Detach -CredentialBridge -StateDirectory $script:stateDirectory -Confirm:$false } |
      Should -Throw '*requires LaunchMode Wait or Interactive*'
  }

  It 'CredentialBridge_WithChromiumBridge_IsRefused' {
    { Start-AceOutpostMeteredHarness -Client Codex -LaunchMode Wait -CredentialBridge -ChromiumProxyBridge -StateDirectory $script:stateDirectory -Confirm:$false } |
      Should -Throw '*CredentialBridge is for console harnesses*'
  }

  It 'CredentialBridge_ChildEnvironmentHasNoCredential_AndUpstreamGetsInjectedAuthorization' {
    $upstream = Start-FakeUpstream
    try {
      $port = ([System.Net.IPEndPoint]$upstream.LocalEndpoint).Port
      $receive = [AceOutpostTests.FakeUpstream]::ServeOnce($upstream, 60000)
      # The child never prints its environment (it may hold unrelated user secrets). It reports only
      # its proxy variable, whether the test credential appears in ANY environment value, and the
      # status line of one CONNECT sent through HTTPS_PROXY.
      $child = @'
"PROXY=" + $env:HTTPS_PROXY
"NODE_USE_ENV_PROXY=" + $env:NODE_USE_ENV_PROXY
$leak = @(Get-ChildItem Env: | Where-Object { $_.Value -like '*bridge-secret-7f3c*' -or $_.Value -like '*bridge-user*' }).Count
"CREDENTIAL_IN_ENV=" + ($leak -gt 0)
try {
  $u = [uri]$env:HTTPS_PROXY
  $c = [System.Net.Sockets.TcpClient]::new('127.0.0.1', $u.Port)
  $s = $c.GetStream(); $s.ReadTimeout = 15000
  $h = [System.Text.Encoding]::ASCII.GetBytes("CONNECT api.example.invalid:443 HTTP/1.1`r`nHost: api.example.invalid:443`r`n`r`n")
  $s.Write($h, 0, $h.Length); $s.Flush()
  $r = [System.IO.StreamReader]::new($s); "STATUS " + $r.ReadLine()
  $c.Dispose()
} catch { "STATUSERR " + $_.Exception.GetType().Name + ': ' + $_.Exception.Message }
exit 0
'@
      $result = Start-AceOutpostMeteredHarness -Client Codex -LaunchMode Wait -CredentialBridge -ProxyPort $port `
        -StateDirectory $script:stateDirectory -HarnessPath $script:pwsh -WorkingDirectory $TestDrive -Confirm:$false `
        -ArgumentList '-NonInteractive', '-Command', $child
      $header = if ($receive.Wait(60000)) { $receive.Result } else { '<timeout>' }
    } finally {
      $upstream.Stop()
    }

    $result.Started | Should -BeTrue
    $result.ExitCode | Should -Be 0
    $result.CredentialBridgeEnabled | Should -BeTrue
    $result.StandardOutput | Should -Match '(?m)^NODE_USE_ENV_PROXY=1\r?$'
    $result.CredentialBridgeEndpoint | Should -Match '^http://127\.0\.0\.1:\d+$'
    $lines = @($result.StandardOutput -split '\r?\n' | Where-Object { $_ })
    $lines | Should -Contain ('PROXY=' + $result.CredentialBridgeEndpoint)
    $lines | Should -Contain 'CREDENTIAL_IN_ENV=False'
    ($lines | Where-Object { $_ -like 'STATUS*' }) | Should -BeExactly 'STATUS HTTP/1.1 403 Forbidden'
    $expected = 'Proxy-Authorization: Basic ' + [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($script:testCredential))
    $header | Should -Match '^CONNECT api\.example\.invalid:443 HTTP/1\.1'
    $header | Should -Match ([regex]::Escape($expected))
    $result.BridgeAcceptedConnectionCount | Should -Be 1
    $result.MeteredTrafficObserved | Should -BeTrue
  }

  It 'InteractiveMode_WithoutBridge_WaitsAndReturnsExitCodeWithoutRedirection' {
    $upstream = Start-FakeUpstream
    try {
      $port = ([System.Net.IPEndPoint]$upstream.LocalEndpoint).Port
      $result = Start-AceOutpostMeteredHarness -Client Codex -LaunchMode Interactive -ProxyPort $port `
        -StateDirectory $script:stateDirectory -HarnessPath $script:pwsh -WorkingDirectory $TestDrive -Confirm:$false `
        -ArgumentList '-NonInteractive', '-Command', 'exit 7'
    } finally { $upstream.Stop() }
    $result.ExitCode | Should -Be 7
    $result.StandardOutput | Should -BeNullOrEmpty
    $result.CredentialBridgeEnabled | Should -BeFalse
  }
}
