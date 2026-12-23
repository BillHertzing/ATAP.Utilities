# Sprint 0017 Task 17.84: the optional list of refused addresses in the proxy bridge. No provider traffic.

#Requires -Module @{ ModuleName = 'Pester'; ModuleVersion = '6.2.0' }

BeforeAll {
  $typeFile = Join-Path $PSScriptRoot '..\..\lib\AceOutpostDesktopProxyBridge.types.ps1'
  $sourceMatch = [regex]::Match((Get-Content -LiteralPath $typeFile -Raw), "(?s)Add-Type @'\r?\n(?<Source>.*)\r?\n'@")
  if (-not $sourceMatch.Success) { throw "Could not extract the C# bridge source from '$typeFile'." }
  Add-Type -TypeDefinition ($sourceMatch.Groups['Source'].Value `
      -replace 'namespace ATAP\.Utilities\.PowerShell', 'namespace ATAP.Utilities.PowerShell.RefusedHostTests')
  $script:list = [string[]]@('.chatgpt.com', 'api.openai.com')

  # Returns whether the bridge opened a connection to its upstream, and what the caller got back.
  function Send-TestTarget([string]$Line, [string[]]$RefusedHosts = $script:list, [switch]$OldConstructor) {
    $upstream = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
    $upstream.Start()
    $type = [ATAP.Utilities.PowerShell.RefusedHostTests.AceOutpostDesktopProxyBridge]
    $port = $upstream.LocalEndpoint.Port
    $bridge = if ($OldConstructor) { $type::new($port, 'test-user:test-secret') } else { $type::new($port, 'test-user:test-secret', $RefusedHosts) }
    $client = [System.Net.Sockets.TcpClient]::new()
    try {
      $bridge.Start()
      $bridge.SetAllowedRootProcess($PID)
      $accept = $upstream.AcceptTcpClientAsync()
      $client.Connect([System.Net.IPAddress]::Loopback, $bridge.LocalPort)
      $stream = $client.GetStream()
      $stream.ReadTimeout = 10000
      $stream.Write([Text.Encoding]::ASCII.GetBytes("$Line`r`nHost: x`r`n`r`n"))
      $answer = $stream.ReadAsync([byte[]]::new(12), 0, 12)
      $first = [System.Threading.Tasks.Task]::WaitAny([System.Threading.Tasks.Task[]]@($accept, $answer), 10000)
      [pscustomobject]@{ Relayed = $first -eq 0; Refused = $bridge.RefusedHostCounts; Accepted = $bridge.AcceptedConnectionCount }
    } finally { $client.Dispose(); $bridge.Dispose(); $upstream.Stop() }
  }
}

Describe 'AceOutpostDesktopProxyBridge refused hosts' -Tag 'Unit' {
  It 'refuses <Line> as <Entry>' -ForEach @(
    @{ Line = 'CONNECT ab.chatgpt.com:443 HTTP/1.1'; Entry = '.chatgpt.com' }
    @{ Line = 'CONNECT a.b.ChatGPT.com.:443 HTTP/1.1'; Entry = '.chatgpt.com' }
    @{ Line = 'CONNECT api.openai.com:443 HTTP/1.1'; Entry = 'api.openai.com' }
    @{ Line = 'CONNECT API.OPENAI.COM:8443 HTTP/1.1'; Entry = 'api.openai.com' }
    @{ Line = 'CONNECT user@api.openai.com:443 HTTP/1.1'; Entry = 'api.openai.com' }
    @{ Line = 'GET http://api.openai.com/v1/responses HTTP/1.1'; Entry = 'api.openai.com' }
    @{ Line = 'GET /v1/responses HTTP/1.1'; Entry = '(unreadable)' }
    @{ Line = 'CONNECT api.openai.com:443'; Entry = '(unreadable)' }
  ) {
    $result = Send-TestTarget $Line
    $result.Relayed | Should -BeFalse
    $result.Refused[$Entry] | Should -Be 1
    $result.Accepted | Should -Be 0
  }

  It 'relays <_>' -ForEach 'CONNECT chatgpt.com:443 HTTP/1.1', 'CONNECT notchatgpt.com:443 HTTP/1.1', 'CONNECT x.api.openai.com:443 HTTP/1.1',
    'CONNECT api.openai.com.example.test:443 HTTP/1.1', 'GET http://example.test/?u=api.openai.com HTTP/1.1', 'CONNECT [::1]:443 HTTP/1.1' {
    $result = Send-TestTarget $_
    $result.Relayed | Should -BeTrue
    $result.Refused.Count | Should -Be 0
  }

  It 'does not look at the address without a list' -ForEach 'CONNECT api.openai.com:443 HTTP/1.1', 'GET /v1/responses HTTP/1.1' {
    (Send-TestTarget $_ -OldConstructor).Relayed | Should -BeTrue
    (Send-TestTarget $_ -RefusedHosts @()).Relayed | Should -BeTrue
  }
}
