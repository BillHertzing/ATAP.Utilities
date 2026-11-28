#Requires -Version 7.0
# Standalone operator/test-support script run with pwsh -File; not a module function file, so the module cmdlet-shape
# and PSFramework-logging rules do not apply. Its output is results, not logs.
<#
.SYNOPSIS
  Probes the deployed AI Proxy for the human-in-the-loop cases in AIProxy-HumanInTheLoop-Procedures.md.

.DESCRIPTION
  Sends requests to the proxy listener on 127.0.0.1 and reports only status lines. No probe changes the proxy,
  the service, a certificate store or any file except the results JSON.

  Cases HITL-01, HITL-03 and HITL-04 need no credential, and a chat may run them.
  Cases HITL-05, HITL-06, HITL-07, HITL-08, HITL-12 and HITL-13 use real proxy client credentials:
  THE OPERATOR RUNS THEM, not a chat. Each credential is resolved by SecretName with Get-SecretATAP inside this
  script, used for the request and cleared; it is never printed or written. HITL-07 sends one real request to
  api.anthropic.com (GET /api/hello) through the proxy.

  TLS through the proxy is validated with the machine's normal trust, so the proxy's interception root must be
  trusted on this host (the AceOutpost interception root in LocalMachine\Root).

.EXAMPLE
  pwsh -NonInteractive -File .\Invoke-AIProxyHitlProbe.ps1 -Case HITL-01,HITL-03,HITL-04

.EXAMPLE
  # Operator only. SecretNames are the per-client names in the production binding file.
  pwsh -File .\Invoke-AIProxyHitlProbe.ps1 -Case HITL-05,HITL-06,HITL-07,HITL-08,HITL-12,HITL-13 `
    -ClaudeCodeSecretName '<name>' -CodexSecretName '<name>' -ClaudeDesktopSecretName '<name>'
#>
[CmdletBinding()]
param(
  # One or more of HITL-01, -03, -04, -05, -06, -07, -08, -12, -13; a comma-separated string also works under pwsh -File.
  [Parameter(Mandatory)][string[]]$Case,
  [ValidateRange(1, 65535)][int]$ProxyPort = 50055,
  [string]$ClaudeCodeSecretName,
  [string]$CodexSecretName,
  [string]$ClaudeDesktopSecretName,
  [string]$OutputDirectory
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$supported = 'HITL-01', 'HITL-03', 'HITL-04', 'HITL-05', 'HITL-06', 'HITL-07', 'HITL-08', 'HITL-12', 'HITL-13'
$Case = @($Case | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$unknown = @($Case | Where-Object { $_ -cnotin $supported })
if ($unknown) { throw "Unsupported case(s): $($unknown -join ', '). Supported: $($supported -join ', ')." }

function Get-ProbeOutputDirectory {
  param([string]$Requested)
  if ($Requested) { return $Requested }
  $root = @($env:ARTIFACTS_PATH, [Environment]::GetEnvironmentVariable('ARTIFACTS_PATH', 'User'),
    [Environment]::GetEnvironmentVariable('ARTIFACTS_PATH', 'Machine')) | Where-Object { $_ } | Select-Object -First 1
  if (-not $root) { throw 'ARTIFACTS_PATH is not configured; pass -OutputDirectory.' }
  Join-Path $root 'AgentWork\AIProxy-HumanInTheLoop'
}

function Get-ProxyCredentialText {
  # Returns "client:password" for one proxy client. The caller must clear the result after use.
  param([string]$SecretName, [string]$Client)
  if ([string]::IsNullOrWhiteSpace($SecretName)) { throw "This case needs the SecretName for the $Client proxy client." }
  if (-not (Get-Command -Name Get-SecretATAP -ErrorAction SilentlyContinue)) { throw 'Get-SecretATAP is not available in this session.' }
  $text = Get-SecretATAP -SecretName $SecretName
  if ($text -isnot [string] -or $text.IndexOf(':') -le 0) { throw "Secret $SecretName is not a client:password value." }
  $text
}

function New-BasicHeader {
  param([string]$CredentialText)
  'Basic ' + [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($CredentialText))
}

function Connect-Proxy {
  $client = [System.Net.Sockets.TcpClient]::new([System.Net.Sockets.AddressFamily]::InterNetwork)
  $client.ReceiveTimeout = 15000; $client.SendTimeout = 15000
  $client.Connect([System.Net.IPAddress]::Loopback, $ProxyPort)
  $client
}

function Write-Ascii {
  param($Stream, [string]$Text)
  $bytes = [Text.Encoding]::ASCII.GetBytes($Text)
  $Stream.Write($bytes, 0, $bytes.Length)
  $Stream.Flush()
}

function Read-HttpStatus {
  # Reads one bounded HTTP header block and returns its status line.
  param($Stream)
  $header = [System.IO.MemoryStream]::new()
  $suffix = 0
  while ($header.Length -lt 32768) {
    $next = $Stream.ReadByte()
    if ($next -lt 0) { break }
    $header.WriteByte([byte]$next)
    $suffix = (($suffix -shl 8) -bor $next) -band 0xFFFFFFFF
    if ($suffix -eq 0x0D0A0D0A) { break }
  }
  $text = [Text.Encoding]::ASCII.GetString($header.ToArray())
  if (-not $text) { return '<connection closed>' }
  ($text -split "`r`n", 2)[0]
}

function Get-StatusCode {
  param([string]$StatusLine)
  if ($StatusLine -match '^HTTP/1\.[01] (\d{3}) ') { [int]$Matches[1] } else { 0 }
}

function Send-ClearRequest {
  param([string]$Request)
  $client = Connect-Proxy
  try {
    $stream = $client.GetStream()
    Write-Ascii $stream $Request
    Read-HttpStatus $stream
  } finally { $client.Dispose() }
}

function Send-ConnectRequest {
  param([string]$Authority, [string]$Authorization)
  $auth = if ($Authorization) { "Proxy-Authorization: $Authorization`r`n" } else { '' }
  Send-ClearRequest "CONNECT $Authority HTTP/1.1`r`nHost: $Authority`r`n$auth`r`n"
}

function Send-InterceptedGet {
  # CONNECT as a client, TLS to the proxy's interception certificate, then one GET. Returns the inner status line.
  param([string]$HostName, [string]$Authorization, [string]$Path, [string]$TlsHost = $HostName)
  $client = Connect-Proxy
  try {
    $stream = $client.GetStream()
    Write-Ascii $stream "CONNECT ${HostName}:443 HTTP/1.1`r`nHost: ${HostName}:443`r`nProxy-Authorization: $Authorization`r`n`r`n"
    $connect = Read-HttpStatus $stream
    if ((Get-StatusCode $connect) -ne 200) { return "CONNECT refused: $connect" }
    $tls = [System.Net.Security.SslStream]::new($stream, $false)
    try {
      $options = [System.Net.Security.SslClientAuthenticationOptions]::new()
      $options.TargetHost = $TlsHost
      $options.ApplicationProtocols = [System.Collections.Generic.List[System.Net.Security.SslApplicationProtocol]]@([System.Net.Security.SslApplicationProtocol]::Http11)
      $tls.AuthenticateAsClient($options)
      Write-Ascii $tls "GET $Path HTTP/1.1`r`nHost: $HostName`r`nConnection: close`r`n`r`n"
      Read-HttpStatus $tls
    } finally { $tls.Dispose() }
  } finally { $client.Dispose() }
}

function New-Check {
  param([string]$CaseId, [string]$Check, [string]$Expected, [string]$Observed, [bool]$Passed)
  [pscustomobject]@{ Case = $CaseId; Check = $Check; Expected = $Expected; Observed = $Observed; Result = if ($Passed) { 'Pass' } else { 'Fail' } }
}

$results = [System.Collections.Generic.List[object]]::new()
$credentials = @{}
try {
  function Get-Auth {
    param([string]$Client)
    if (-not $credentials.ContainsKey($Client)) {
      $name = switch ($Client) { 'claude-code' { $ClaudeCodeSecretName } 'codex' { $CodexSecretName } 'claude-desktop' { $ClaudeDesktopSecretName } }
      $credentials[$Client] = Get-ProxyCredentialText -SecretName $name -Client $Client
    }
    New-BasicHeader $credentials[$Client]
  }

  foreach ($id in $Case) {
    switch ($id) {
      'HITL-01' {
        $listen = @(Get-NetTCPConnection -LocalAddress 127.0.0.1 -LocalPort $ProxyPort -State Listen -ErrorAction SilentlyContinue)
        $owner = if ($listen) { (Get-Process -Id $listen[0].OwningProcess -ErrorAction SilentlyContinue).ProcessName } else { '' }
        $results.Add((New-Check $id "IPv4 loopback listener on 127.0.0.1:$ProxyPort" 'one listener' "$($listen.Count) listener(s), process '$owner'" ($listen.Count -eq 1)))
        $ready = Get-WinEvent -FilterHashtable @{ LogName = 'Application'; Id = 42111 } -MaxEvents 1 -ErrorAction SilentlyContinue
        $gate = Get-WinEvent -FilterHashtable @{ LogName = 'Application'; Id = 42110 } -MaxEvents 1 -ErrorAction SilentlyContinue
        $gateResult = if ($gate -and $gate.Message -match '"result":"(\w+)"') { $Matches[1] } else { 'none' }
        $readyAfterGate = [bool]($ready -and $gate -and $ready.TimeCreated -ge $gate.TimeCreated)
        $observedEvents = "42110 result=$gateResult at $($gate.TimeCreated); 42111 at $($ready.TimeCreated)"
        $results.Add((New-Check $id 'latest admission event 42110 is PASS and listener-ready 42111 follows it' 'PASS, then 42111' $observedEvents ($gateResult -eq 'PASS' -and $readyAfterGate)))
      }
      'HITL-03' {
        $status = Send-ConnectRequest 'api.anthropic.com:443' $null
        $results.Add((New-Check $id 'CONNECT without Proxy-Authorization' '407' $status ((Get-StatusCode $status) -eq 407)))
      }
      'HITL-04' {
        # A deliberately wrong, synthetic credential: not a secret.
        $status = Send-ConnectRequest 'claude.ai:443' (New-BasicHeader 'claude-desktop:invalid-synthetic-value')
        $results.Add((New-Check $id 'CONNECT claude.ai:443 with an invalid synthetic credential' '403 (407 accepted)' $status ((Get-StatusCode $status) -in 403, 407)))
      }
      'HITL-05' {
        $status = Send-ClearRequest ("POST https://api.anthropic.com/v1/unlisted HTTP/1.1`r`nHost: api.anthropic.com`r`n" +
          "Proxy-Authorization: $(Get-Auth 'codex')`r`nContent-Length: 0`r`nConnection: close`r`n`r`n")
        $results.Add((New-Check $id 'codex POST to unlisted provider path /v1/unlisted' '403' $status ((Get-StatusCode $status) -eq 403)))
      }
      'HITL-06' {
        foreach ($probe in @(@('claude.ai:443', 'codex'), @('claude.ai:443', 'claude-code'), @('claude.ai:444', 'claude-desktop'), @('unlisted.invalid:443', 'claude-desktop'))) {
          $status = Send-ConnectRequest $probe[0] (Get-Auth $probe[1])
          $results.Add((New-Check $id "tunnel CONNECT $($probe[0]) as $($probe[1])" '403' $status ((Get-StatusCode $status) -eq 403)))
        }
      }
      'HITL-07' {
        $allowed = Send-InterceptedGet 'api.anthropic.com' (Get-Auth 'claude-code') '/api/hello'
        $code = Get-StatusCode $allowed
        $results.Add((New-Check $id 'claude-code GET /api/hello (exact startup probe) is forwarded' 'an upstream status, not 403' $allowed ($code -ne 0 -and $code -ne 403)))
        $other = Send-InterceptedGet 'api.anthropic.com' (Get-Auth 'codex') '/api/hello'
        $results.Add((New-Check $id 'codex GET /api/hello' '403' $other ((Get-StatusCode $other) -eq 403)))
        $query = Send-InterceptedGet 'api.anthropic.com' (Get-Auth 'claude-code') '/api/hello?fixture=true'
        $results.Add((New-Check $id 'claude-code GET /api/hello?fixture=true' '403' $query ((Get-StatusCode $query) -eq 403)))
      }
      'HITL-08' {
        try {
          $observed = Send-InterceptedGet 'api.anthropic.com' (Get-Auth 'claude-code') '/api/hello' -TlsHost 'chatgpt.com'
          $passed = $false
        } catch {
          $observed = "TLS refused: $($_.Exception.GetType().Name)"
          $passed = $true
        }
        $results.Add((New-Check $id 'CONNECT api.anthropic.com then TLS SNI chatgpt.com' 'TLS closed before forwarding' $observed $passed))
      }
      'HITL-12' {
        $credentialText = $credentials['codex']
        if (-not $credentialText) { $null = Get-Auth 'codex'; $credentialText = $credentials['codex'] }
        $user, $secret = $credentialText -split ':', 2
        $handler = [System.Net.Http.SocketsHttpHandler]::new()
        $handler.UseProxy = $true
        $handler.Proxy = [System.Net.WebProxy]::new([Uri]"http://127.0.0.1:$ProxyPort")
        $handler.Proxy.Credentials = [System.Net.NetworkCredential]::new($user, $secret)
        $secret = $null
        $invoker = [System.Net.Http.HttpMessageInvoker]::new($handler, $true)
        $socket = [System.Net.WebSockets.ClientWebSocket]::new()
        $socket.Options.CollectHttpResponseDetails = $true
        try {
          try {
            $socket.ConnectAsync([Uri]'wss://chatgpt.com/backend-api/codex/fixture-denied', $invoker, [Threading.CancellationToken]::None).GetAwaiter().GetResult()
            $observed = "opened ($($socket.State))"
          } catch { $observed = "refused, HTTP $([int]$socket.HttpStatusCode)" }
        } finally { $socket.Dispose(); $invoker.Dispose() }
        $results.Add((New-Check $id 'codex WebSocket to unlisted path /backend-api/codex/fixture-denied' 'refused with 403' $observed ($observed -eq 'refused, HTTP 403')))
      }
      'HITL-13' {
        $client = Connect-Proxy
        try {
          $stream = $client.GetStream()
          Write-Ascii $stream "CONNECT chatgpt.com:443 HTTP/1.1`r`nHost: chatgpt.com:443`r`nProxy-Authorization: $(Get-Auth 'codex')`r`n`r`n"
          $connect = Read-HttpStatus $stream
          $observed = "CONNECT: $connect"; $passed = $false
          if ((Get-StatusCode $connect) -eq 200) {
            $tls = [System.Net.Security.SslStream]::new($stream, $false)
            try {
              $options = [System.Net.Security.SslClientAuthenticationOptions]::new()
              $options.TargetHost = 'chatgpt.com'
              $options.ApplicationProtocols = [System.Collections.Generic.List[System.Net.Security.SslApplicationProtocol]]@([System.Net.Security.SslApplicationProtocol]::Http2)
              $tls.AuthenticateAsClient($options)
              $alpn = $tls.NegotiatedApplicationProtocol.ToString()
              Write-Ascii $tls "PRI * HTTP/2.0`r`n`r`nSM`r`n`r`n"
              $tls.Write([byte[]](0, 0, 0, 4, 0, 0, 0, 0, 0), 0, 9); $tls.Flush()
              $frame = [byte[]]::new(9); $tls.ReadExactly($frame, 0, 9)
              $length = ($frame[0] -shl 16) -bor ($frame[1] -shl 8) -bor $frame[2]
              $extended = $false
              if ($frame[3] -eq 4 -and $length -le 1024 -and $length % 6 -eq 0) {
                $settings = [byte[]]::new($length); if ($length) { $tls.ReadExactly($settings, 0, $length) }
                for ($offset = 0; $offset -lt $length; $offset += 6) {
                  $key = ($settings[$offset] -shl 8) -bor $settings[$offset + 1]
                  $value = ($settings[$offset + 2] -shl 24) -bor ($settings[$offset + 3] -shl 16) -bor ($settings[$offset + 4] -shl 8) -bor $settings[$offset + 5]
                  if ($key -eq 8 -and $value -eq 1) { $extended = $true }
                }
              }
              $observed = "ALPN=$alpn; SETTINGS_ENABLE_CONNECT_PROTOCOL=$([int]$extended)"
              $passed = $alpn -eq 'h2' -and $extended
            } finally { $tls.Dispose() }
          }
        } finally { $client.Dispose() }
        $results.Add((New-Check $id 'codex CONNECT chatgpt.com, TLS with ALPN h2, server SETTINGS' 'h2 and ENABLE_CONNECT_PROTOCOL=1' $observed $passed))
      }
    }
  }
} finally {
  foreach ($key in @($credentials.Keys)) { $credentials[$key] = $null }
  $credentials.Clear()
}

$directory = Get-ProbeOutputDirectory $OutputDirectory
$null = New-Item -ItemType Directory -Path $directory -Force
$path = Join-Path $directory ('AIProxy-HITL-Probe-{0:yyyyMMdd-HHmmss}.json' -f [DateTime]::UtcNow)
[ordered]@{ schemaVersion = 1; host = $env:COMPUTERNAME; proxyPort = $ProxyPort; ranAtUtc = [DateTime]::UtcNow.ToString('o')
  ranBy = [Environment]::UserName; cases = $Case; checks = $results } | ConvertTo-Json -Depth 4 |
  Set-Content -LiteralPath $path -Encoding utf8NoBOM
$results | Format-Table -AutoSize -Wrap | Out-String -Width 200
"Results: $path"
