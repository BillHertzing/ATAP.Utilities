# Sprint 0017 Task 17.84: the private gateway that adds the OpenAI key for one Codex process.
#
# Tests T1 (request rules), T2 (caller check) and T7 (lifetime) of the design. No Codex and no
# provider traffic: the upstream is a stand-in AceOutpost listener on 127.0.0.1 with a disposable
# certificate for api.openai.com. The gateway has no other way out. Every key here is made up.

#Requires -Module @{ ModuleName = 'Pester'; ModuleVersion = '6.2.0' }

BeforeAll {
  # A private copy of the type, so that an installed module cannot supply the one under test.
  $typeFile = Join-Path $PSScriptRoot '..\..\private\Import-AceOutpostCodexApiGatewayType.ps1'
  $sourceMatch = [regex]::Match((Get-Content -LiteralPath $typeFile -Raw), "(?s)Add-Type [^\r\n]*@'\r?\n(?<Source>.*)\r?\n'@")
  if (-not $sourceMatch.Success) { throw "Could not extract the C# source from '$typeFile'." }
  Add-Type -TypeDefinition ($sourceMatch.Groups['Source'].Value `
      -replace 'namespace ATAP\.Utilities\.PowerShell', 'namespace ATAP.Utilities.PowerShell.SourceTests' `
      -replace 'AceOutpostCodexApiGateway', 'CodexApiGatewayUnderTest')

  Add-Type -TypeDefinition @'
using System;
using System.Collections.Concurrent;
using System.IO;
using System.Net;
using System.Net.Security;
using System.Net.Sockets;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace ATAP.Utilities.PowerShell.SourceTests
{
    public sealed class SeenRequest
    {
        public string Connect;
        public string Head;
        public string Body;
    }

    // Plays the AceOutpost listener and, behind it, api.openai.com. It never opens a connection.
    public sealed class StandInAceOutpost : IDisposable
    {
        private readonly TcpListener listener = new TcpListener(IPAddress.Loopback, 0);
        private readonly X509Certificate2 certificate;
        public readonly ConcurrentQueue<SeenRequest> Requests = new ConcurrentQueue<SeenRequest>();
        public readonly ConcurrentQueue<string> Connects = new ConcurrentQueue<string>();
        public readonly ManualResetEventSlim SendRest = new ManualResetEventSlim(true);
        public readonly ManualResetEventSlim GatewayLeft = new ManualResetEventSlim(false);
        public string ConnectAnswer = "HTTP/1.1 200 Connection Established\r\n\r\n";
        public string Head = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nx-request-id: req_test1\r\nopenai-organization: test-org\r\nSet-Cookie: a=b\r\n";
        public string First = "data: one\n\n";
        public string Rest = "data: two\n\n";
        public bool CutOff;

        public StandInAceOutpost(X509Certificate2 certificate) { this.certificate = certificate; listener.Start(); _ = Accept(); }
        public int Port => ((IPEndPoint)listener.LocalEndpoint).Port;

        private async Task Accept()
        {
            while (true)
            {
                TcpClient client;
                try { client = await listener.AcceptTcpClientAsync(); } catch { return; }
                _ = Task.Run(() => Handle(client));
            }
        }

        private void Handle(TcpClient client)
        {
            using (client)
            {
                try
                {
                    NetworkStream plain = client.GetStream();
                    string connect = ReadHead(plain);
                    Connects.Enqueue(connect);
                    plain.Write(Encoding.ASCII.GetBytes(ConnectAnswer));
                    using (SslStream tls = new SslStream(plain))
                    {
                        tls.AuthenticateAsServer(certificate);
                        // Like a real server, it keeps the connection open, so that a reused one would show.
                        while (true)
                        {
                            string head = ReadHead(tls);
                            int length = 0;
                            foreach (string line in head.Split("\r\n"))
                                if (line.StartsWith("Content-Length:", StringComparison.OrdinalIgnoreCase)) length = int.Parse(line.Substring(15));
                            byte[] body = new byte[length];
                            tls.ReadExactly(body);
                            Requests.Enqueue(new SeenRequest { Connect = connect, Head = head, Body = Encoding.UTF8.GetString(body) });
                            int total = Encoding.UTF8.GetByteCount(First + Rest);
                            tls.Write(Encoding.UTF8.GetBytes(Head + "Content-Length: " + total + "\r\n\r\n" + First));
                            tls.Flush();
                            if (CutOff) return;
                            bool watched = !SendRest.IsSet;
                            if (watched)
                            {
                                Task<int> gone = tls.ReadAsync(new byte[1], 0, 1);
                                Task.Run(() => { try { gone.Wait(); } catch { } GatewayLeft.Set(); });
                            }
                            SendRest.Wait(20000);
                            tls.Write(Encoding.UTF8.GetBytes(Rest));
                            tls.Flush();
                            if (watched) return;
                        }
                    }
                }
                catch { }
            }
        }

        private static string ReadHead(Stream stream)
        {
            StringBuilder text = new StringBuilder();
            while (text.Length < 70000)
            {
                int value = stream.ReadByte();
                if (value < 0) throw new EndOfStreamException();
                text.Append((char)value);
                if (value == 10 && text.Length >= 4 && text.ToString(text.Length - 4, 4) == "\r\n\r\n") return text.ToString();
            }
            throw new InvalidDataException();
        }

        public void Dispose() { SendRest.Set(); listener.Stop(); }
    }

    // Carries bytes between a caller and the gateway from inside the test process.
    public sealed class Carrier : IDisposable
    {
        private readonly TcpListener listener = new TcpListener(IPAddress.Loopback, 0);
        public Carrier(int target)
        {
            listener.Start();
            _ = Task.Run(async () =>
            {
                while (true)
                {
                    TcpClient a;
                    try { a = await listener.AcceptTcpClientAsync(); } catch { return; }
                    TcpClient b = new TcpClient(); b.Connect(IPAddress.Loopback, target);
                    _ = a.GetStream().CopyToAsync(b.GetStream());
                    _ = b.GetStream().CopyToAsync(a.GetStream()).ContinueWith(_ => { a.Close(); b.Close(); });
                }
            });
        }
        public int Port => ((IPEndPoint)listener.LocalEndpoint).Port;
        public void Dispose() { listener.Stop(); }
    }
}
'@

  $script:gatewayType = [ATAP.Utilities.PowerShell.SourceTests.CodexApiGatewayUnderTest]
  $script:key = 'made-up-key-for-unit-tests-only'
  $script:keySha256 = [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData([Text.Encoding]::ASCII.GetBytes($script:key)))

  function New-TestAuthority([string]$Name) {
    $rsa = [System.Security.Cryptography.RSA]::Create(2048)
    $request = [System.Security.Cryptography.X509Certificates.CertificateRequest]::new("CN=$Name", $rsa, 'SHA256', [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
    $request.CertificateExtensions.Add([System.Security.Cryptography.X509Certificates.X509BasicConstraintsExtension]::new($true, $false, 0, $true))
    $request.CreateSelfSigned([DateTimeOffset]::UtcNow.AddHours(-1), [DateTimeOffset]::UtcNow.AddHours(4))
  }

  function New-TestServerCertificate($Issuer, [string]$DnsName) {
    $rsa = [System.Security.Cryptography.RSA]::Create(2048)
    $request = [System.Security.Cryptography.X509Certificates.CertificateRequest]::new("CN=$DnsName", $rsa, 'SHA256', [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
    $names = [System.Security.Cryptography.X509Certificates.SubjectAlternativeNameBuilder]::new()
    $names.AddDnsName($DnsName)
    $request.CertificateExtensions.Add($names.Build())
    $issued = $request.Create($Issuer, [DateTimeOffset]::UtcNow.AddMinutes(-30), [DateTimeOffset]::UtcNow.AddHours(2), [guid]::NewGuid().ToByteArray())
    $withKey = [System.Security.Cryptography.X509Certificates.RSACertificateExtensions]::CopyWithPrivateKey($issued, $rsa)
    # Windows TLS cannot use a key that exists only in memory. This one is removed on Dispose.
    [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($withKey.Export('Pfx'))
  }

  $script:root = New-TestAuthority 'Test Interception Root'
  $script:otherRoot = New-TestAuthority 'Test Other Root'
  $script:serverCertificate = New-TestServerCertificate $script:root 'api.openai.com'
  $script:rootSha256 = [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($script:root.RawData))
  $script:rootPem = Join-Path $TestDrive 'root.pem'
  Set-Content -LiteralPath $script:rootPem -Value $script:root.ExportCertificatePem() -NoNewline

  function New-TestGateway {
    param([int]$ProxyPort = $script:upstream.Port, [hashtable]$With = @{}, [int]$BindTo = 0)
    $value = @{ Credential = 'test-user:test-secret'; Pem = $script:rootPem; RootSha256 = $script:rootSha256; Key = $script:key
      KeySha256 = $script:keySha256; Organization = 'org-test'; Project = 'proj_test'; OrganizationHeader = ''; Models = [string[]]@('model-a', 'model-b')
      Tiers = [string[]]@('default'); HostedTools = [string[]]@() }
    foreach ($name in $With.Keys) { $value[$name] = $With[$name] }
    $gateway = [ATAP.Utilities.PowerShell.SourceTests.CodexApiGatewayUnderTest]::new($ProxyPort, $value.Credential, $value.Pem, $value.RootSha256,
      $value.Key, $value.KeySha256, $value.Organization, $value.Project, $value.OrganizationHeader, $value.Models, $value.Tiers, $value.HostedTools)
    $script:gateways.Add($gateway)
    $gateway.Start()
    if ($BindTo) { $gateway.BindToProcess($BindTo) }
    $gateway
  }

  function New-TestRequest {
    param([int]$Port, [string]$Line = 'POST /v1/responses HTTP/1.1', [string]$Body = '{"model":"model-a","store":false,"input":[]}',
      [string[]]$Headers = @(), [string[]]$Without = @())
    $standard = [ordered]@{ 'Host' = "127.0.0.1:$Port"; 'Content-Type' = 'application/json'; 'Content-Length' = [Text.Encoding]::UTF8.GetByteCount($Body) }
    $lines = @($Line) + @($standard.Keys | Where-Object { $_ -notin $Without } | ForEach-Object { "${_}: $($standard[$_])" }) + $Headers
    ($lines -join "`r`n") + "`r`n`r`n" + $Body
  }

  # Sends the text and returns everything that comes back until the connection closes.
  function Send-TestText {
    param([int]$Port, [string]$Text)
    $client = [System.Net.Sockets.TcpClient]::new()
    try {
      $client.Connect([System.Net.IPAddress]::Loopback, $Port)
      $stream = $client.GetStream()
      $stream.ReadTimeout = 15000
      $received = [System.IO.MemoryStream]::new()
      try {
        $stream.Write([Text.Encoding]::UTF8.GetBytes($Text))
        $stream.CopyTo($received)
      } catch [System.IO.IOException] { }
      [Text.Encoding]::UTF8.GetString($received.ToArray())
    } finally { $client.Dispose() }
  }

  # Fails instead of waiting for ever when the connection ends early.
  function Read-TestPart([System.IO.Stream]$Stream) {
    $buffer = [byte[]]::new(4096)
    $count = $Stream.Read($buffer, 0, $buffer.Length)
    if ($count -eq 0) { throw 'The connection closed before the expected text arrived.' }
    [Text.Encoding]::UTF8.GetString($buffer, 0, $count)
  }

  function Send-TestRequest {
    param($Gateway, [hashtable]$With = @{})
    Send-TestText -Port $Gateway.LocalPort -Text (New-TestRequest -Port $Gateway.LocalPort @With)
  }

  function Wait-Until([scriptblock]$Condition, [int]$Seconds = 15) {
    $deadline = [datetime]::UtcNow.AddSeconds($Seconds)
    while (-not (& $Condition)) {
      if ([datetime]::UtcNow -gt $deadline) { return $false }
      Start-Sleep -Milliseconds 25
    }
    $true
  }

  function Test-PortOpen([int]$Port) {
    $client = [System.Net.Sockets.TcpClient]::new()
    try { $client.Connect([System.Net.IPAddress]::Loopback, $Port); $true } catch { $false } finally { $client.Dispose() }
  }

  # An ordinary program: waits for a file that holds a port, sends one valid request there and
  # writes the answer. With -Depth it asks a program that it starts to do so.
  $script:pwshPath = (Get-Command pwsh -CommandType Application | Select-Object -First 1).Source
  $script:callerPath = Join-Path $TestDrive 'caller.ps1'
  Set-Content -LiteralPath $script:callerPath -Value @'
param([string]$Go, [string]$Out, [int]$Depth = 0)
if ($Depth -gt 0) {
  & (Get-Process -Id $PID).Path -NoLogo -NonInteractive -File $PSCommandPath $Go $Out ($Depth - 1)
  Start-Sleep -Seconds 60
  return
}
[System.IO.File]::WriteAllText("$Go.ready", '')
while (-not (Test-Path -LiteralPath $Go)) { Start-Sleep -Milliseconds 25 }
Start-Sleep -Milliseconds 50
$port = [int](Get-Content -LiteralPath $Go -Raw)
$body = '{"model":"model-a","store":false,"input":[]}'
$text = "POST /v1/responses HTTP/1.1`r`nHost: 127.0.0.1:$port`r`nContent-Type: application/json`r`nContent-Length: $($body.Length)`r`n`r`n$body"
$client = [System.Net.Sockets.TcpClient]::new()
$client.Connect([System.Net.IPAddress]::Loopback, $port)
$stream = $client.GetStream()
$memory = [System.IO.MemoryStream]::new()
try { $stream.Write([Text.Encoding]::UTF8.GetBytes($text)); $stream.CopyTo($memory) } catch { }
[System.IO.File]::WriteAllText("$Out.part", 'ANSWER:' + [Text.Encoding]::UTF8.GetString($memory.ToArray()))
[System.IO.File]::Move("$Out.part", $Out)
Start-Sleep -Seconds 60
'@

  function Start-TestCaller([int]$Depth = 0) {
    $base = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
    $process = Start-Process -FilePath $script:pwshPath -WindowStyle Hidden -PassThru -ArgumentList @(
      '-NoLogo', '-NonInteractive', '-File', "`"$($script:callerPath)`"", "`"$base.go`"", "`"$base.out`"", $Depth)
    $script:processes.Add($process)
    [pscustomobject]@{ Process = $process; Id = $process.Id; Go = "$base.go"; Out = "$base.out" }
  }

  function Get-CallerAnswer($Caller, [int]$Port) {
    [System.IO.File]::WriteAllText($Caller.Go, "$Port")
    if (-not (Wait-Until { Test-Path -LiteralPath $Caller.Out } 45)) { throw 'The test caller did not answer.' }
    [System.IO.File]::ReadAllText($Caller.Out)
  }
}

Describe 'AceOutpostCodexApiGateway' -Tag 'Unit' {
  BeforeEach {
    $script:gateways = [System.Collections.Generic.List[object]]::new()
    $script:processes = [System.Collections.Generic.List[object]]::new()
    $script:upstream = [ATAP.Utilities.PowerShell.SourceTests.StandInAceOutpost]::new($script:serverCertificate)
  }
  AfterEach {
    foreach ($gateway in $script:gateways) { $gateway.Dispose() }
    foreach ($process in $script:processes) { if (-not $process.HasExited) { $process.Kill($true) }; $process.Dispose() }
    $script:upstream.Dispose()
  }
  AfterAll {
    foreach ($certificate in $script:root, $script:otherRoot, $script:serverCertificate) { $certificate.Dispose() }
  }

  Context 'T1 request rules' {
    It 'sends a valid request to api.openai.com through AceOutpost and returns the answer' {
      $gateway = New-TestGateway -BindTo $PID
      $answer = Send-TestRequest $gateway
      $answer | Should -Match '^HTTP/1\.1 200 '
      $answer | Should -Match 'Transfer-Encoding: chunked'
      $answer | Should -Match '(?s)data: one.*data: two.*\r\n0\r\n\r\n$'
      $answer | Should -Match 'x-request-id: req_test1'
      $answer | Should -Not -Match 'Set-Cookie|openai-organization'
      $seen = @($script:upstream.Requests)
      $seen.Count | Should -Be 1
      $seen[0].Connect | Should -Match '^CONNECT api\.openai\.com:443 HTTP/1\.1\r\n'
      $seen[0].Connect | Should -Match 'Proxy-Authorization: Basic dGVzdC11c2VyOnRlc3Qtc2VjcmV0\r\n'
      $seen[0].Head | Should -Match '^POST /v1/responses HTTP/1\.1\r\n'
      $seen[0].Head | Should -Match '\r\nHost: api\.openai\.com\r\n'
      $seen[0].Body | Should -BeExactly '{"service_tier":"default","model":"model-a","store":false,"input":[]}'
      $gateway.ForwardedRequestCount | Should -Be 1
      $gateway.AnsweredRequestCount | Should -Be 1
      $gateway.FirstRequestId | Should -Be 'req_test1'
      $gateway.ObservedOrganization | Should -Be 'test-org'
      $gateway.Refusals.Count | Should -Be 0
    }

    It 'replaces sign-in, account and project headers and keeps the others' {
      $gateway = New-TestGateway -BindTo $PID
      $null = Send-TestRequest $gateway @{ Headers = @(
          'authorization: Bearer caller-value', 'OpenAI-Organization: caller-value', 'openai-project: caller-value', 'ChatGPT-Account-ID: caller-value',
          'Cookie: caller-value', 'Proxy-Authorization: caller-value', 'x-api-key: caller-value', 'api-key: caller-value',
          'X-Forwarded-For: caller-value', 'Connection: x-hop', 'x-hop: caller-value', 'Accept: text/event-stream', 'User-Agent: codex-test', 'x-codex-window-id: kept') }
      $head = @($script:upstream.Requests)[0].Head
      $head | Should -Not -Match 'caller-value'
      @([regex]::Matches($head, "(?m)^Authorization: Bearer $([regex]::Escape($script:key))\r$")).Count | Should -Be 1
      @([regex]::Matches($head, '(?im)^authorization:')).Count | Should -Be 1
      $head | Should -Match '(?m)^OpenAI-Organization: org-test\r$'
      $head | Should -Match '(?m)^OpenAI-Project: proj_test\r$'
      $head | Should -Match '(?m)^x-codex-window-id: kept\r$'
      $head | Should -Match '(?m)^User-Agent: codex-test\r$'
      $head | Should -Match '(?m)^Accept: text/event-stream\r$'
    }

    It 'accepts a chunked request body' {
      $gateway = New-TestGateway -BindTo $PID
      $text = New-TestRequest -Port $gateway.LocalPort -Without 'Content-Length' -Headers 'Transfer-Encoding: chunked' -Body "10`r`n{`"model`":`"model-`r`n12`r`nb`",`"store`":false }`r`n0`r`n`r`n"
      Send-TestText -Port $gateway.LocalPort -Text $text | Should -Match '^HTTP/1\.1 200 '
      @($script:upstream.Requests)[0].Body | Should -BeExactly '{"service_tier":"default","model":"model-b","store":false }'
    }

    It 'refuses <Label> without contacting AceOutpost' -ForEach @(
      @{ Label = 'GET /v1/models'; Code = 'PathRefused'; Status = 403; With = @{ Line = 'GET /v1/models HTTP/1.1' } }
      @{ Label = 'another method'; Code = 'PathRefused'; Status = 403; With = @{ Line = 'GET /v1/responses HTTP/1.1' } }
      @{ Label = 'another path'; Code = 'PathRefused'; Status = 403; With = @{ Line = 'POST /v1/responses/compact HTTP/1.1' } }
      @{ Label = 'a query'; Code = 'PathRefused'; Status = 403; With = @{ Line = 'POST /v1/responses?a=b HTTP/1.1' } }
      @{ Label = 'a full address'; Code = 'PathRefused'; Status = 403; With = @{ Line = 'POST https://chatgpt.com/v1/responses HTTP/1.1' } }
      @{ Label = 'CONNECT'; Code = 'PathRefused'; Status = 403; With = @{ Line = 'CONNECT chatgpt.com:443 HTTP/1.1' } }
      @{ Label = 'HTTP/1.0'; Code = 'PathRefused'; Status = 403; With = @{ Line = 'POST /v1/responses HTTP/1.0' } }
      @{ Label = 'another host name'; Code = 'HostRefused'; Status = 400; With = @{ Without = 'Host'; Headers = 'Host: example.test' } }
      @{ Label = 'two host names'; Code = 'HostRefused'; Status = 400; With = @{ Headers = 'Host: example.test' } }
      @{ Label = 'both length headers'; Code = 'LengthInvalid'; Status = 400; With = @{ Headers = 'Transfer-Encoding: chunked' } }
      @{ Label = 'a repeated length'; Code = 'LengthInvalid'; Status = 400; With = @{ Headers = 'Content-Length: 5' } }
      @{ Label = 'no length'; Code = 'LengthInvalid'; Status = 400; With = @{ Without = 'Content-Length' } }
      @{ Label = 'a signed length'; Code = 'LengthInvalid'; Status = 400; With = @{ Without = 'Content-Length'; Headers = 'Content-Length: +30' } }
      @{ Label = 'another transfer encoding'; Code = 'LengthInvalid'; Status = 400; With = @{ Without = 'Content-Length'; Headers = 'Transfer-Encoding: gzip, chunked' } }
      @{ Label = 'a bad chunk size'; Code = 'LengthInvalid'; Status = 400; With = @{ Without = 'Content-Length'; Headers = 'Transfer-Encoding: chunked'; Body = "zz`r`n" } }
      @{ Label = 'a body that is too large'; Code = 'BodyTooLarge'; Status = 413; With = @{ Without = 'Content-Length'; Headers = 'Content-Length: 99999999999' } }
      @{ Label = 'very large headers'; Code = 'HeadersTooLarge'; Status = 431; With = @{ Headers = "x-large: $('a' * 70000)" } }
      @{ Label = 'a folded header'; Code = 'HeadersInvalid'; Status = 400; With = @{ Headers = 'x-a: 1', ' folded' } }
      @{ Label = 'a space before the colon'; Code = 'HeadersInvalid'; Status = 400; With = @{ Headers = 'Content-Length : 5' } }
      @{ Label = 'a single line feed in a header'; Code = 'HeadersInvalid'; Status = 400; With = @{ Headers = "x-a: 1`nAuthorization: x" } }
      @{ Label = 'another content type'; Code = 'ContentTypeRefused'; Status = 415; With = @{ Without = 'Content-Type'; Headers = 'Content-Type: text/plain' } }
      @{ Label = 'a compressed body'; Code = 'EncodingRefused'; Status = 415; With = @{ Headers = 'Content-Encoding: zstd' } }
      @{ Label = 'a body that is not JSON'; Code = 'BodyInvalid'; Status = 400; With = @{ Body = 'model=model-a' } }
      @{ Label = 'a JSON array'; Code = 'BodyInvalid'; Status = 400; With = @{ Body = '[{"model":"model-a"}]' } }
      @{ Label = 'an empty body'; Code = 'BodyInvalid'; Status = 400; With = @{ Body = '' } }
      @{ Label = 'another model'; Code = 'ModelRefused'; Status = 403; With = @{ Body = '{"model":"model-c"}' } }
      @{ Label = 'another casing of a model'; Code = 'ModelRefused'; Status = 403; With = @{ Body = '{"model":"MODEL-A"}' } }
      @{ Label = 'no model'; Code = 'ModelRefused'; Status = 403; With = @{ Body = '{"input":[]}' } }
      @{ Label = 'a model that is not text'; Code = 'ModelRefused'; Status = 403; With = @{ Body = '{"model":["model-a"]}' } }
      @{ Label = 'two models'; Code = 'BodyInvalid'; Status = 400; With = @{ Body = '{"model":"model-c","\u006dodel":"model-a"}' } }
    ) {
      $gateway = New-TestGateway -BindTo $PID
      $answer = Send-TestRequest $gateway $With
      $answer | Should -Match "^HTTP/1\.1 $Status "
      $answer | Should -Match "`"code`":`"$Code`""
      $gateway.Refusals[$Code] | Should -Be 1
      $gateway.RefusedRequestCount | Should -Be 1
      $gateway.ForwardedRequestCount | Should -Be 0
      $script:upstream.Connects.Count | Should -Be 0
    }

    It 'answers OpenAI status <Status> with <Expected> and never passes on its text' -ForEach @(
      @{ Status = 401; Expected = 403; Code = 'UpstreamAuthRefused' }
      @{ Status = 403; Expected = 403; Code = 'UpstreamAuthRefused' }
      @{ Status = 400; Expected = 400; Code = 'invalid_thing' }
      @{ Status = 429; Expected = 429; Code = 'invalid_thing' }
      @{ Status = 503; Expected = 503; Code = 'invalid_thing' }
      @{ Status = 307; Expected = 502; Code = 'RedirectRefused' }
    ) {
      $script:upstream.Head = "HTTP/1.1 $Status Test`r`nContent-Type: application/json`r`nLocation: https://chatgpt.com/v1/responses`r`nWWW-Authenticate: Bearer`r`nretry-after: 7`r`n"
      $script:upstream.First = '{"error":{"message":"Incorrect API key provided: made-up*only","code":"invalid_thing"'
      $script:upstream.Rest = '}}'
      $gateway = New-TestGateway -BindTo $PID
      $answer = Send-TestRequest $gateway
      $answer | Should -Match "^HTTP/1\.1 $Expected "
      $answer | Should -Match "`"code`":`"$Code`""
      $answer | Should -Not -Match 'Incorrect|made-up|Location|WWW-Authenticate'
      if ($Status -eq 429) { $answer | Should -Match 'retry-after: 7' }
      $script:upstream.Connects.Count | Should -Be 1 -Because 'nothing is retried or followed'
    }

    It 'does not pass on an error code that is not a plain name' {
      $script:upstream.Head = "HTTP/1.1 400 Test`r`n"
      $script:upstream.First = '{"error":{"code":"sk-Secret123"}}'
      $script:upstream.Rest = ''
      Send-TestRequest (New-TestGateway -BindTo $PID) | Should -Match '"code":"Upstream400"'
    }

    It 'refuses when AceOutpost <Label>' -ForEach @(
      @{ Label = 'does not answer'; Case = 'Stopped' }
      @{ Label = 'refuses the connection'; Case = 'Refused' }
      @{ Label = 'shows a certificate from another root'; Case = 'OtherRoot' }
      @{ Label = 'shows a certificate for another name'; Case = 'OtherName' }
    ) {
      $extra = $null
      try {
        $issuer = if ($Case -eq 'OtherRoot') { $script:otherRoot } else { $script:root }
        $name = if ($Case -eq 'OtherName') { 'chatgpt.com' } else { 'api.openai.com' }
        $extra = New-TestServerCertificate $issuer $name
        $script:upstream.Dispose()
        $script:upstream = [ATAP.Utilities.PowerShell.SourceTests.StandInAceOutpost]::new($extra)
        if ($Case -eq 'Refused') { $script:upstream.ConnectAnswer = "HTTP/1.1 407 Proxy Authentication Required`r`n`r`n" }
        $gateway = New-TestGateway -BindTo $PID
        if ($Case -eq 'Stopped') { $script:upstream.Dispose() }
        $answer = Send-TestRequest $gateway
        $answer | Should -Match '^HTTP/1\.1 502 '
        $answer | Should -Match '"code":"UpstreamUnavailable"'
        $script:upstream.Requests.Count | Should -Be 0 -Because 'the key must not be sent'
        $gateway.AnsweredRequestCount | Should -Be 0
      } finally { if ($null -ne $extra) { $extra.Dispose() } }
    }

    It 'passes on the first part of an answer before the rest exists' {
      $script:upstream.SendRest.Reset()
      $gateway = New-TestGateway -BindTo $PID
      $client = [System.Net.Sockets.TcpClient]::new()
      try {
        $client.Connect([System.Net.IPAddress]::Loopback, $gateway.LocalPort)
        $stream = $client.GetStream()
        $stream.ReadTimeout = 10000
        $stream.Write([Text.Encoding]::UTF8.GetBytes((New-TestRequest -Port $gateway.LocalPort)))
        $text = ''
        while ($text -notmatch 'data: one') { $text += Read-TestPart $stream }
        $text | Should -Not -Match 'data: two'
        $script:upstream.SendRest.Set()
        while ($text -notmatch '0\r\n\r\n$') { $text += Read-TestPart $stream }
        $text | Should -Match 'data: two'
      } finally { $client.Dispose() }
    }

    It 'opens a new connection to OpenAI for every request' {
      $gateway = New-TestGateway -BindTo $PID
      1..2 | ForEach-Object { Send-TestRequest $gateway | Should -Match '^HTTP/1\.1 200 ' }
      $script:upstream.Requests.Count | Should -Be 2
      $script:upstream.Connects.Count | Should -Be 2
    }

    It 'does not mark an answer that was cut off as complete' {
      $script:upstream.CutOff = $true
      $answer = Send-TestRequest (New-TestGateway -BindTo $PID)
      $answer | Should -Match 'data: one'
      $answer | Should -Not -Match '0\r\n\r\n$'
    }

    It 'ends the OpenAI request when the caller leaves' {
      $script:upstream.SendRest.Reset()
      $gateway = New-TestGateway -BindTo $PID
      $client = [System.Net.Sockets.TcpClient]::new()
      $client.Connect([System.Net.IPAddress]::Loopback, $gateway.LocalPort)
      $client.GetStream().Write([Text.Encoding]::UTF8.GetBytes((New-TestRequest -Port $gateway.LocalPort)))
      Wait-Until { $script:upstream.Requests.Count -eq 1 } | Should -BeTrue
      $client.Dispose()
      $script:upstream.GatewayLeft.Wait(10000) | Should -BeTrue
    }

    It 'closes for good when another organization answers' {
      $gateway = New-TestGateway -BindTo $PID -With @{ OrganizationHeader = 'expected-org' }
      Send-TestRequest $gateway | Should -Match '"code":"OrganizationMismatch"'
      $gateway.IsClosed | Should -BeTrue
      $gateway.CloseReason | Should -Be 'OrganizationMismatch'
      Test-PortOpen $gateway.LocalPort | Should -BeFalse
    }

    It 'stays open when the expected organization answers' {
      $gateway = New-TestGateway -BindTo $PID -With @{ OrganizationHeader = 'test-org' }
      Send-TestRequest $gateway | Should -Match '^HTTP/1\.1 200 '
      $gateway.IsClosed | Should -BeFalse
    }

    It 'cannot be created with <Label>, and the message does not show the key' -ForEach @(
      @{ Label = 'another key'; With = @{ Key = 'made-up-other-key' } }
      @{ Label = 'a key with a line break'; With = @{ Key = "made-up`r`nx: y" } }
      @{ Label = 'no key'; With = @{ Key = '' } }
      @{ Label = 'an invalid key hash'; With = @{ KeySha256 = 'made-up' } }
      @{ Label = 'another root'; With = @{ RootSha256 = 'A' * 64 } }
      @{ Label = 'an invalid proxy credential'; With = @{ Credential = 'made-up' } }
      @{ Label = 'no model'; With = @{ Models = [string[]]@() } }
      @{ Label = 'no service tier'; With = @{ Tiers = [string[]]@() } }
      @{ Label = 'an unknown service tier'; With = @{ Tiers = [string[]]@('default', 'made-up') } }
      @{ Label = 'an unknown tool type'; With = @{ HostedTools = [string[]]@('made-up') } }
      @{ Label = 'a project with a line break'; With = @{ Project = "proj_a`r`nx: made-up" } }
    ) {
      $caught = $null
      try { $null = New-TestGateway -With $With } catch { $caught = $_ }
      $caught | Should -Not -BeNullOrEmpty
      "$caught" | Should -Not -Match 'made-up'
    }
  }

  # Design-Step6-Tier-And-Tools-V2.md. {0} in a body stands for the start of a valid request.
  Context 'T1 model, price and tool rules' {
    BeforeAll {
      function Send-TestBody($Gateway, [string]$Body) { Send-TestRequest $Gateway @{ Body = $Body.Replace('{0}', '"model":"model-a","store":false') } }
      $script:image = @{ HostedTools = [string[]]@('image_generation') }
    }

    It 'refuses <Label> (<Code>)' -ForEach @(
      # Rule 1
      @{ Label = 'a repeated service tier'; Code = 'BodyInvalid'; Body = '{{0},"service_tier":"priority","service_tier":"default"}' }
      @{ Label = 'a repeated name with an escape'; Code = 'BodyInvalid'; Body = '{{0},"tools":[],"\u0074ools":[{"type":"web_search"}]}' }
      @{ Label = 'a repeated tool type'; Code = 'BodyInvalid'; Body = '{{0},"tools":[{"type":"web_search","type":"function"}]}' }
      # Rule 2
      @{ Label = 'previous_response_id'; Code = 'FieldRefused'; Value = 'previous_response_id'; Body = '{{0},"previous_response_id":"r"}' }
      @{ Label = 'conversation'; Code = 'FieldRefused'; Value = 'conversation'; Body = '{{0},"conversation":"c"}' }
      @{ Label = 'prompt'; Code = 'FieldRefused'; Value = 'prompt'; Body = '{{0},"prompt":{"id":"p"}}' }
      @{ Label = 'background'; Code = 'FieldRefused'; Value = 'background'; Body = '{{0},"background":true}' }
      @{ Label = 'moderation'; Code = 'FieldRefused'; Value = 'moderation'; Body = '{{0},"moderation":{"model":"m"}}' }
      @{ Label = 'access_programs'; Code = 'FieldRefused'; Value = 'access_programs'; Body = '{{0},"access_programs":{}}' }
      @{ Label = 'an unknown field'; Code = 'FieldRefused'; Value = 'new_field'; Body = '{{0},"new_field":1}' }
      @{ Label = 'another spelling of a field'; Code = 'FieldRefused'; Value = '(other)'; Body = '{{0},"Service_Tier":"priority"}' }
      @{ Label = 'storing the session'; Code = 'FieldRefused'; Value = 'store'; Body = '{"model":"model-a","store":true}' }
      @{ Label = 'no store field'; Code = 'FieldRefused'; Value = 'store'; Body = '{"model":"model-a"}' }
      # Rule 3
      @{ Label = 'another model'; Code = 'ModelRefused'; Value = 'gpt-0.1-mini'; Body = '{"model":"gpt-0.1-mini","store":false}' }
      @{ Label = 'a model that is a sentence'; Code = 'ModelRefused'; Value = '(other)'; Body = '{"model":"some private text","store":false}' }
      @{ Label = 'a model with a line break'; Code = 'ModelRefused'; Value = '(other)'; Body = '{"model":"model-a\n","store":false}' }
      @{ Label = 'no model'; Code = 'ModelRefused'; Value = '(other)'; Body = '{"store":false}' }
      # Rule 4
      @{ Label = 'priority service'; Code = 'ServiceTierRefused'; Value = 'priority'; Body = '{{0},"service_tier":"priority"}' }
      @{ Label = 'fast service'; Code = 'ServiceTierRefused'; Value = 'fast'; Body = '{{0},"service_tier":"fast"}' }
      @{ Label = 'ultrafast service'; Code = 'ServiceTierRefused'; Value = 'ultrafast'; Body = '{{0},"service_tier":"ultrafast"}' }
      @{ Label = 'scale service'; Code = 'ServiceTierRefused'; Value = 'scale'; Body = '{{0},"service_tier":"scale"}' }
      @{ Label = 'flex service'; Code = 'ServiceTierRefused'; Value = 'flex'; Body = '{{0},"service_tier":"flex"}' }
      @{ Label = 'the tier of the project'; Code = 'ServiceTierRefused'; Value = 'auto'; Body = '{{0},"service_tier":"auto"}' }
      @{ Label = 'a null tier'; Code = 'ServiceTierRefused'; Value = '(other)'; Body = '{{0},"service_tier":null}' }
      @{ Label = 'a tier that is a number'; Code = 'ServiceTierRefused'; Value = '(other)'; Body = '{{0},"service_tier":1}' }
      @{ Label = 'another casing of a tier'; Code = 'ServiceTierRefused'; Value = '(other)'; Body = '{{0},"service_tier":"Default"}' }
      # Rule 5
      @{ Label = 'pro reasoning'; Code = 'FieldRefused'; Value = 'mode'; Body = '{{0},"reasoning":{"effort":"low","mode":"pro"}}' }
      @{ Label = 'reasoning that is text'; Code = 'FieldRefused'; Value = 'reasoning'; Body = '{{0},"reasoning":"pro"}' }
      # Rule 6
      @{ Label = 'tools that are not a list'; Code = 'ToolRefused'; Value = 'tools'; Body = '{{0},"tools":{"type":"web_search"}}' }
      @{ Label = 'item tools that are not a list'; Code = 'ToolRefused'; Value = 'tools'; Body = '{{0},"input":[{"type":"additional_tools","tools":{"type":"web_search"}}]}' }
      @{ Label = 'a reference to an earlier item'; Code = 'ItemRefused'; Value = 'item_reference'; Body = '{{0},"input":[{"type":"item_reference","id":"i"}]}' }
      @{ Label = 'a reference without a type'; Code = 'ItemRefused'; Value = '(other)'; Body = '{{0},"input":[{"id":"i"}]}' }
      @{ Label = 'an item that is text'; Code = 'ItemRefused'; Value = '(other)'; Body = '{{0},"input":["hello"]}' }
      @{ Label = 'an unknown item after a known one'; Code = 'ItemRefused'; Value = 'new_item'; Body = '{{0},"input":[{"type":"message"},{"type":"new_item","add_tools":[{"type":"web_search"}]}]}' }
      @{ Label = 'a program item'; Code = 'ItemRefused'; Value = 'program'; Body = '{{0},"input":[{"type":"program","code":"1"}]}' }
      @{ Label = 'another casing of an item type'; Code = 'ItemRefused'; Value = '(other)'; Body = '{{0},"input":[{"type":"Message"}]}' }
      @{ Label = 'harmless tools in a message'; Code = 'ToolRefused'; Value = 'message'; Body = '{{0},"input":[{"type":"message","tools":[{"type":"function"}]}]}' }
      @{ Label = 'input that is an object'; Code = 'FieldRefused'; Value = 'input'; Body = '{{0},"input":{"type":"additional_tools"}}' }
      @{ Label = 'tools in a configuration update'; Code = 'ToolRefused'; Value = 'configuration_update'; Body = '{{0},"input":[{"type":"configuration_update","tools":[]}]}' }
      @{ Label = 'a model in a configuration update'; Code = 'ToolRefused'; Value = 'configuration_update'; Body = '{{0},"input":[{"type":"configuration_update","model":"model-c"}]}' }
      @{ Label = 'pro reasoning in a configuration update'; Code = 'FieldRefused'; Value = 'mode'; Body = '{{0},"input":[{"type":"configuration_update","reasoning":{"effort":"low","mode":"pro"}}]}' }
      @{ Label = 'a reasoning summary in a configuration update'; Code = 'FieldRefused'; Value = 'summary'; Body = '{{0},"input":[{"type":"configuration_update","reasoning":{"effort":"low","summary":"auto"}}]}' }
      # Rule 7
      @{ Label = 'a tool without a type'; Code = 'ToolRefused'; Value = '(other)'; Body = '{{0},"tools":[{"name":"t"}]}' }
      @{ Label = 'a tool that is text'; Code = 'ToolRefused'; Value = '(other)'; Body = '{{0},"tools":["web_search"]}' }
      @{ Label = 'a namespace in a namespace'; Code = 'ToolRefused'; Value = 'namespace'; Body = '{{0},"tools":[{"type":"namespace","tools":[{"type":"namespace","tools":[]}]}]}' }
      @{ Label = 'a namespace without tools'; Code = 'ToolRefused'; Value = 'namespace'; Body = '{{0},"tools":[{"type":"namespace"}]}' }
      @{ Label = 'tool search run by OpenAI'; Code = 'ToolRefused'; Value = 'tool_search'; Body = '{{0},"tools":[{"type":"tool_search","execution":"server"}]}' }
      @{ Label = 'tool search without a place'; Code = 'ToolRefused'; Value = 'tool_search'; Body = '{{0},"tools":[{"type":"tool_search"}]}' }
      # Rule 9
      @{ Label = 'a tool choice that names a tool'; Code = 'ToolRefused'; Value = 'tool_choice'; Body = '{{0},"tool_choice":{"type":"image_generation"}}' }
      @{ Label = 'an unknown tool choice'; Code = 'ToolRefused'; Value = 'tool_choice'; Body = '{{0},"tool_choice":"image_generation"}' }
      # Rule 10
      @{ Label = 'a cache for 12 hours'; Code = 'FieldRefused'; Value = 'ttl'; Body = '{{0},"prompt_cache_options":{"ttl":"12h"}}' }
      @{ Label = 'a prewarmed cache'; Code = 'FieldRefused'; Value = 'prewarm'; Body = '{{0},"prompt_cache_options":{"ttl":"30m","prewarm":true}}' }
      @{ Label = 'empty cache options'; Code = 'FieldRefused'; Value = 'ttl'; Body = '{{0},"prompt_cache_options":{}}' }
      @{ Label = 'null cache options'; Code = 'FieldRefused'; Value = 'prompt_cache_options'; Body = '{{0},"prompt_cache_options":null}' }
    ) {
      $gateway = New-TestGateway -BindTo $PID
      $answer = Send-TestBody $gateway $Body
      $answer | Should -Match "`"code`":`"$Code`""
      $answer | Should -Match "^HTTP/1\.1 $(if ($Code -eq 'BodyInvalid') { 400 } else { 403 }) "
      if ($Value) {
        $gateway.RefusedValues.Keys | Should -BeExactly "${Code}: $Value"
        $gateway.RefusedValues["${Code}: $Value"] | Should -Be 1
      } else { $gateway.RefusedValues.Count | Should -Be 0 }
      $gateway.ForwardedRequestCount | Should -Be 0
      $script:upstream.Connects.Count | Should -Be 0
    }

    It 'refuses the tool type <_> everywhere' -ForEach @(
      'web_search', 'web_search_2025_08_26', 'web_search_preview', 'image_generation', 'file_search', 'code_interpreter', 'mcp', 'computer', 'computer_use_preview',
      'shell', 'apply_patch', 'programmatic_tool_calling', 'video_read', 'clock', 'new_tool'
    ) {
      $gateway = New-TestGateway -BindTo $PID
      $tools = "[{`"type`":`"function`",`"name`":`"f`"},{`"type`":`"$_`"}]"
      $places = @(
        "{{0},`"tools`":$tools}"
        "{{0},`"input`":[{`"type`":`"message`",`"role`":`"user`"},{`"type`":`"additional_tools`",`"tools`":$tools}]}"
        "{{0},`"input`":[{`"type`":`"tool_search_output`",`"tools`":$tools}]}"
        "{{0},`"tools`":[{`"type`":`"namespace`",`"tools`":[]},{`"type`":`"$_`"}]}"
        "{{0},`"tools`":[{`"type`":`"namespace`",`"tools`":$tools}]}"
      )
      foreach ($body in $places) { Send-TestBody $gateway $body | Should -Match '"code":"ToolRefused"' -Because $body }
      $gateway.RefusedValues["ToolRefused: $_"] | Should -Be $places.Count
      $gateway.ToolTypes[$_] | Should -Be $places.Count
      $script:upstream.Connects.Count | Should -Be 0
    }

    It 'accepts <Label> and changes nothing but the tier' -ForEach @(
      @{ Label = 'the tools of Codex'; Body = '{{0},"tools":[{"type":"function","name":"f"},{"type":"custom","name":"c"},{"type":"namespace","name":"n","tools":[{"type":"function"},{"type":"custom"}]},{"type":"tool_search","execution":"client"}]}' }
      @{ Label = 'additional tools'; Body = '{{0},"input":[{"type":"additional_tools","role":"developer","tools":[{"type":"custom","name":"exec"}]}]}' }
      @{ Label = 'a function with a parameter named model'; Body = '{{0},"tools":[{"type":"function","parameters":{"properties":{"model":{"type":"string"},"service_tier":{"type":"web_search"}}}}]}' }
      @{ Label = 'text that looks like a tool'; Body = '{{0},"input":[{"type":"message","role":"user","content":[{"type":"input_text","text":"{\"type\":\"web_search\",\"service_tier\":\"priority\"}"}]}]}' }
      @{ Label = 'input that is text'; Body = '{{0},"input":"hello"}' }
      @{ Label = 'a configuration update for reasoning'; Body = '{{0},"input":[{"type":"configuration_update","id":"c","reasoning":{"effort":"high"}}]}' }
      @{ Label = 'every field that Codex can send'; Body = '{{0},"stream":true,"input":[],"tools":[],"tool_choice":"auto","parallel_tool_calls":false,"reasoning":{"effort":"low","summary":"auto","context":"all"},"stream_options":{},"include":[],"prompt_cache_key":"k","prompt_cache_options":{"ttl":"30m"},"text":{},"client_metadata":{},"request_country":"US"}' }
      @{ Label = 'no reasoning'; Body = '{{0},"reasoning":null}' }
      @{ Label = 'white space'; Body = " `r`n`t{ {0} , `"input`" : [ ] }`n" }
    ) {
      $gateway = New-TestGateway -BindTo $PID
      Send-TestBody $gateway $Body | Should -Match '^HTTP/1\.1 200 '
      $sent = $Body.Replace('{0}', '"model":"model-a","store":false')
      @($script:upstream.Requests)[0].Body | Should -BeExactly $sent.Insert($sent.IndexOf('{') + 1, '"service_tier":"default",')
      $gateway.RefusedValues.Count | Should -Be 0
    }

    It 'accepts the item type <_>' -ForEach @(
      'additional_tools', 'message', 'agent_message', 'reasoning', 'local_shell_call', 'function_call', 'function_call_output', 'tool_search_call',
      'tool_search_output', 'custom_tool_call', 'custom_tool_call_output', 'web_search_call', 'image_generation_call', 'compaction',
      'configuration_update', 'compaction_trigger', 'context_compaction'
    ) {
      $gateway = New-TestGateway -BindTo $PID
      Send-TestBody $gateway "{{0},`"input`":[{`"type`":`"$_`"}]}" | Should -Match '^HTTP/1\.1 200 '
      $gateway.RefusedValues.Count | Should -Be 0
    }

    It 'records a refused model name of <Length> characters as <Recorded>' -ForEach @(
      @{ Length = 64; Recorded = 'x' * 64 }
      @{ Length = 65; Recorded = '(other)' }
    ) {
      $gateway = New-TestGateway -BindTo $PID
      $null = Send-TestRequest $gateway @{ Body = "{`"model`":`"$('x' * $Length)`",`"store`":false}" }
      $gateway.RefusedValues.Keys | Should -BeExactly "ModelRefused: $Recorded"
    }

    It 'leaves a request that names the standard tier as it is' {
      $gateway = New-TestGateway -BindTo $PID
      Send-TestBody $gateway '{{0},"service_tier":"default"}' | Should -Match '^HTTP/1\.1 200 '
      @($script:upstream.Requests)[0].Body | Should -BeExactly '{"model":"model-a","store":false,"service_tier":"default"}'
    }

    It 'adds the tier to an empty object without a comma' {
      $insert = $script:gatewayType.GetMethod('InsertStandardTier', [System.Reflection.BindingFlags]'NonPublic, Static')
      $result = $insert.Invoke($null, @(, [Text.Encoding]::UTF8.GetBytes('{ }')))
      [Text.Encoding]::UTF8.GetString($result) | Should -BeExactly '{"service_tier":"default" }'
    }

    It 'accepts another tier only when the binding allows it, and an absent one only with the standard tier' {
      $gateway = New-TestGateway -BindTo $PID -With @{ Tiers = [string[]]@('flex') }
      Send-TestBody $gateway '{{0},"service_tier":"flex"}' | Should -Match '^HTTP/1\.1 200 '
      Send-TestBody $gateway '{{0}}' | Should -Match '"code":"ServiceTierRefused"'
      $gateway.RefusedValues.Keys | Should -BeExactly 'ServiceTierRefused: (absent)'
    }

    # Rule 8
    It 'accepts an allowed image tool with <Label>: <Accepted>' -ForEach @(
      @{ Label = 'a listed model'; Accepted = $true; Tool = '"model":"model-b"' }
      @{ Label = 'two listed models'; Accepted = $true; Tool = '"model":"model-b","svg":{"model":"model-a"}' }
      @{ Label = 'no model'; Accepted = $false; Tool = '"size":"auto"' }
      @{ Label = 'an unlisted model'; Accepted = $false; Tool = '"model":"model-c"' }
      @{ Label = 'an unlisted svg model'; Accepted = $false; Tool = '"model":"model-b","svg":{"model":"model-c"}' }
      @{ Label = 'an svg part without a model'; Accepted = $false; Tool = '"model":"model-b","svg":{}' }
      @{ Label = 'an svg part that is null'; Accepted = $false; Tool = '"model":"model-b","svg":null' }
    ) {
      $gateway = New-TestGateway -BindTo $PID -With $script:image
      $answer = Send-TestBody $gateway "{{0},`"input`":[{`"type`":`"additional_tools`",`"tools`":[{`"type`":`"image_generation`",$Tool}]}]}"
      if ($Accepted) { $answer | Should -Match '^HTTP/1\.1 200 ' } else {
        $answer | Should -Match '"code":"ToolModelRefused"'
        $gateway.RefusedValues.Keys | Should -BeExactly 'ToolModelRefused: image_generation'
        $script:upstream.Connects.Count | Should -Be 0
      }
    }

    It 'allows only the tool types that the binding names, and none of them in a namespace' {
      $gateway = New-TestGateway -BindTo $PID -With @{ HostedTools = [string[]]@('web_search') }
      Send-TestBody $gateway '{{0},"tools":[{"type":"web_search"}]}' | Should -Match '^HTTP/1\.1 200 '
      Send-TestBody $gateway '{{0},"tools":[{"type":"image_generation","model":"model-a"}]}' | Should -Match '"code":"ToolRefused"'
      Send-TestBody $gateway '{{0},"tools":[{"type":"namespace","tools":[{"type":"web_search"}]}]}' | Should -Match '"code":"ToolRefused"'
    }

    # Rule 11
    It 'passes on the header <_>' -ForEach @(
      'accept', 'user-agent', 'originator', 'session-id', 'thread-id', 'x-client-request-id', 'x-codex-beta-features', 'x-codex-exclude',
      'x-codex-exclude-stream-fields', 'x-codex-turn-metadata', 'x-codex-window-id', 'x-openai-internal-codex-responses-lite'
    ) {
      $gateway = New-TestGateway -BindTo $PID
      Send-TestRequest $gateway @{ Headers = "${_}: test/1" } | Should -Match '^HTTP/1\.1 200 '
      @($script:upstream.Requests)[0].Head | Should -Match "(?im)^${_}: test/1\r$"
      $gateway.DroppedHeaders.Count | Should -Be 0
    }

    It 'leaves out every other header and records only its name' {
      $gateway = New-TestGateway -BindTo $PID
      $names = 'authorization', 'chatgpt-account-id', 'openai-beta', 'openai-project', 'x-codex-routing-hint', 'x-new-header', 'x-openai-internal-codex-residency'
      Send-TestRequest $gateway @{ Headers = @($names | ForEach-Object { "$($_.ToUpperInvariant()): caller-value" }) + 'X_~odd: caller-value' + 'Accept-Encoding: gzip' } |
        Should -Match '^HTTP/1\.1 200 '
      $head = @($script:upstream.Requests)[0].Head
      $head | Should -Not -Match 'caller-value|routing-hint|residency|OpenAI-Beta|x-new-header|odd|gzip'
      $gateway.DroppedHeaders.Keys | Should -BeExactly (@('(other)') + $names)
      $gateway.DroppedHeaders.Values | Should -Be (@(1) * 8)
    }

    It 'leaves out a listed header that belongs to one connection only' {
      $gateway = New-TestGateway -BindTo $PID
      Send-TestRequest $gateway @{ Headers = 'Connection: close, X-Codex-Window-Id', 'x-codex-window-id: caller-value' } | Should -Match '^HTTP/1\.1 200 '
      @($script:upstream.Requests)[0].Head | Should -Not -Match 'caller-value'
      $gateway.DroppedHeaders.Keys | Should -BeExactly 'x-codex-window-id'
    }

    It 'records names and counts for the whole session, never content' {
      $gateway = New-TestGateway -BindTo $PID
      $tool = '{"type":"function","name":"hidden_name","description":"hidden_text","parameters":{"hidden_parameter":1}}'
      $null = Send-TestBody $gateway "{{0},`"input`":[{`"type`":`"message`",`"content`":`"hidden_text`"}],`"tools`":[$tool,$tool]}"
      $null = Send-TestBody $gateway '{{0},"service_tier":"default"}'
      $null = Send-TestBody $gateway '{{0},"service_tier":"priority"}'
      $null = Send-TestBody $gateway '{{0},"tools":[{"type":"mcp","server_label":"hidden_label","server_url":"https://hidden.test"}]}'
      $null = Send-TestBody $gateway '{{0},"tools":[{"type":"Hidden value: 1"}]}'
      $all = $gateway.ServiceTiers, $gateway.ToolTypes, $gateway.RefusedValues, $gateway.DroppedHeaders | ConvertTo-Json -Depth 5
      $all | Should -Not -Match 'hidden'
      $gateway.ServiceTiers.Keys | Should -BeExactly '(absent)', 'default', 'priority'
      $gateway.ServiceTiers.Values | Should -Be 3, 1, 1
      $gateway.ToolTypes.Keys | Should -BeExactly '(other)', 'function', 'mcp'
      $gateway.ToolTypes.Values | Should -Be 1, 2, 1
      $gateway.RefusedValues.Keys | Should -BeExactly 'ServiceTierRefused: priority', 'ToolRefused: (other)', 'ToolRefused: mcp'
    }

    It 'keeps at most 32 different names' {
      $gateway = New-TestGateway -BindTo $PID
      Send-TestRequest $gateway @{ Headers = @(1..40 | ForEach-Object { 'x-new-{0:d2}: 1' -f $_ }) } | Should -Match '^HTTP/1\.1 200 '
      $gateway.DroppedHeaders.Count | Should -Be 33 -Because 'the names beyond 32 share one entry'
      $gateway.DroppedHeaders['(other)'] | Should -Be 8
    }
  }

  Context 'T2 caller check' {
    It 'serves the bound process, and refuses another one' {
      $allowed = Start-TestCaller
      $other = Start-TestCaller
      $gateway = New-TestGateway -BindTo $allowed.Id
      Get-CallerAnswer $other $gateway.LocalPort | Should -BeExactly 'ANSWER:'
      $gateway.Refusals['CallerRefused'] | Should -Be 1
      $script:upstream.Connects.Count | Should -Be 0
      Get-CallerAnswer $allowed $gateway.LocalPort | Should -Match '^ANSWER:HTTP/1\.1 200 '
    }

    It 'refuses a program that the bound process started (<Label>)' -ForEach @(
      @{ Label = 'child'; Depth = 1 }
      @{ Label = 'grandchild'; Depth = 2 }
    ) {
      $allowed = Start-TestCaller -Depth $Depth
      $gateway = New-TestGateway -BindTo $allowed.Id
      Get-CallerAnswer $allowed $gateway.LocalPort | Should -BeExactly 'ANSWER:'
      $gateway.Refusals['CallerRefused'] | Should -Be 1
      $script:upstream.Connects.Count | Should -Be 0
    }

    # Another loopback address can use the same two port numbers at the same time.
    It 'compares both addresses, not only the ports, when it looks up the caller' {
      $find = $script:gatewayType.GetMethod('FindOwner', [System.Reflection.BindingFlags]'NonPublic, Static')
      $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
      $client = [System.Net.Sockets.TcpClient]::new([System.Net.Sockets.AddressFamily]::InterNetwork)
      try {
        $listener.Start()
        $client.Connect($listener.LocalEndpoint)
        $caller = $client.Client.LocalEndPoint
        $server = $client.Client.RemoteEndPoint
        $other = [System.Net.IPAddress]::Parse('127.0.0.2')
        $find.Invoke($null, @($caller, $server)) | Should -Be $PID
        $find.Invoke($null, @([System.Net.IPEndPoint]::new($other, $caller.Port), $server)) | Should -Be 0
        $find.Invoke($null, @($caller, [System.Net.IPEndPoint]::new($other, $server.Port))) | Should -Be 0
      } finally { $client.Dispose(); $listener.Stop() }
    }

    # Windows keeps naming the process that opened a connection, also after that process has ended and
    # another one holds the connection. The bound process hands its connection to this test, then ends.
    It 'refuses a connection that outlives the bound process' {
      $instance = [System.Reflection.BindingFlags]'NonPublic, Instance'
      $handOver = Join-Path $TestDrive 'hand-over.ps1'
      Set-Content -LiteralPath $handOver -Value @'
param([int]$Port, [int]$To, [string]$Out)
$socket = [System.Net.Sockets.Socket]::new('InterNetwork', 'Stream', 'Tcp')
$socket.Connect([System.Net.IPAddress]::Loopback, $Port)
$info = $socket.DuplicateAndClose($To)
[System.IO.File]::WriteAllText("$Out.part", "$([int]$info.Options) $([Convert]::ToBase64String($info.ProtocolInformation))")
[System.IO.File]::Move("$Out.part", $Out)
Start-Sleep -Seconds 60
'@
      $out = Join-Path $TestDrive 'hand-over.txt'
      $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
      $held = $accepted = $null
      try {
        $listener.Start()
        $process = Start-Process -FilePath $script:pwshPath -WindowStyle Hidden -PassThru -ArgumentList @(
          '-NoLogo', '-NonInteractive', '-File', "`"$handOver`"", $listener.LocalEndpoint.Port, $PID, "`"$out`"")
        $script:processes.Add($process)
        Wait-Until { Test-Path -LiteralPath $out } 45 | Should -BeTrue
        $options, $protocol = [System.IO.File]::ReadAllText($out) -split ' '
        $info = [System.Net.Sockets.SocketInformation]::new()
        $info.Options = [int]$options
        $info.ProtocolInformation = [Convert]::FromBase64String($protocol)
        $held = [System.Net.Sockets.Socket]::new($info)
        $accepted = $listener.AcceptTcpClient()

        # The process is set directly, because the exit watcher would close a bound gateway first.
        $gateway = New-TestGateway
        $script:gatewayType.GetField('allowedProcess', $instance).SetValue($gateway, [System.Diagnostics.Process]::GetProcessById($process.Id))
        $isAllowed = $script:gatewayType.GetMethod('IsAllowedCaller', $instance)
        $isAllowed.Invoke($gateway, @($accepted)) | Should -BeTrue
        $process.Kill()
        $process.WaitForExit()
        $find = $script:gatewayType.GetMethod('FindOwner', [System.Reflection.BindingFlags]'NonPublic, Static')
        $find.Invoke($null, @($accepted.Client.RemoteEndPoint, $accepted.Client.LocalEndPoint)) | Should -Be $process.Id -Because 'otherwise this test proves nothing'
        $isAllowed.Invoke($gateway, @($accepted)) | Should -BeFalse
      } finally {
        if ($null -ne $held) { $held.Dispose() }
        if ($null -ne $accepted) { $accepted.Dispose() }
        $listener.Stop()
      }
    }

    It 'refuses the process of a second session, and the reverse' {
      $first = Start-TestCaller
      $second = Start-TestCaller
      $firstGateway = New-TestGateway -BindTo $first.Id
      $secondGateway = New-TestGateway -BindTo $second.Id
      Get-CallerAnswer $first $secondGateway.LocalPort | Should -BeExactly 'ANSWER:'
      Get-CallerAnswer $second $firstGateway.LocalPort | Should -BeExactly 'ANSWER:'
      $script:upstream.Connects.Count | Should -Be 0
    }

    It 'holds a request until the gateway is bound' {
      $allowed = Start-TestCaller
      Wait-Until { Test-Path -LiteralPath "$($allowed.Go).ready" } 45 | Should -BeTrue
      $gateway = New-TestGateway
      [System.IO.File]::WriteAllText($allowed.Go, "$($gateway.LocalPort)")
      Start-Sleep -Milliseconds 1500
      Test-Path -LiteralPath $allowed.Out | Should -BeFalse
      $gateway.RefusedConnectionCount | Should -Be 0
      $script:upstream.Connects.Count | Should -Be 0
      $gateway.BindToProcess($allowed.Id)
      Get-CallerAnswer $allowed $gateway.LocalPort | Should -Match '^ANSWER:HTTP/1\.1 200 '
    }

    It 'refuses a request when the gateway is not bound in time' {
      $gateway = New-TestGateway
      Send-TestRequest $gateway | Should -BeNullOrEmpty
      $gateway.Refusals['NotBound'] | Should -Be 1
      $script:upstream.Connects.Count | Should -Be 0
    }

    It 'can be bound only once, and only to a running process' {
      $gateway = New-TestGateway
      $ended = Start-Process -FilePath $script:pwshPath -ArgumentList '-NoLogo', '-Version' -WindowStyle Hidden -PassThru
      $ended.WaitForExit()
      { $gateway.BindToProcess($ended.Id) } | Should -Throw
      $ended.Dispose()
      $gateway.BindToProcess($PID)
      { $gateway.BindToProcess($PID) } | Should -Throw '*already bound*'
    }

    # Design-Review.md R2. The process check cannot see who asked the bound process. Step 5 must keep
    # Codex's own network proxy off. Here only the request rules protect the route.
    It 'applies the request rules to a request that the bound process carries for another program' {
      $gateway = New-TestGateway -BindTo $PID
      $carrier = [ATAP.Utilities.PowerShell.SourceTests.Carrier]::new($gateway.LocalPort)
      try {
        Get-CallerAnswer (Start-TestCaller) $carrier.Port | Should -Match '"code":"HostRefused"'
        $script:upstream.Connects.Count | Should -Be 0
        $text = New-TestRequest -Port $gateway.LocalPort -Line 'GET /v1/models HTTP/1.1'
        Send-TestText -Port $carrier.Port -Text $text | Should -Match '"code":"PathRefused"'
        Send-TestText -Port $carrier.Port -Text (New-TestRequest -Port $gateway.LocalPort) | Should -Match '^HTTP/1\.1 200 ' -Because 'this is a known limit'
      } finally { $carrier.Dispose() }
    }
  }

  Context 'T7 lifetime' {
    It 'listens only on 127.0.0.1' {
      $gateway = New-TestGateway
      @(Get-NetTCPConnection -LocalPort $gateway.LocalPort -State Listen).LocalAddress | Should -Be '127.0.0.1'
    }

    It 'closes the port when the bound process <Label>' -ForEach @(@{ Label = 'ends'; Kill = $false }, @{ Label = 'is killed'; Kill = $true }) {
      $process = Start-Process -FilePath $script:pwshPath -WindowStyle Hidden -PassThru -ArgumentList '-NoLogo', '-NonInteractive', '-Command', "Start-Sleep -Seconds $(if ($Kill) { 60 } else { 3 })"
      $script:processes.Add($process)
      $gateway = New-TestGateway -BindTo $process.Id
      Test-PortOpen $gateway.LocalPort | Should -BeTrue
      if ($Kill) { $process.Kill() }
      Wait-Until { $gateway.IsClosed } 30 | Should -BeTrue
      $gateway.CloseReason | Should -Be 'ProcessExited'
      Test-PortOpen $gateway.LocalPort | Should -BeFalse
    }

    It 'closes the port and running requests on Dispose' {
      $script:upstream.SendRest.Reset()
      $gateway = New-TestGateway -BindTo $PID
      $client = [System.Net.Sockets.TcpClient]::new()
      try {
        $client.Connect([System.Net.IPAddress]::Loopback, $gateway.LocalPort)
        $client.GetStream().Write([Text.Encoding]::UTF8.GetBytes((New-TestRequest -Port $gateway.LocalPort)))
        Wait-Until { $script:upstream.Requests.Count -eq 1 } | Should -BeTrue
        $gateway.Dispose()
        $script:upstream.GatewayLeft.Wait(10000) | Should -BeTrue
        Test-PortOpen $gateway.LocalPort | Should -BeFalse
        { $gateway.Dispose() } | Should -Not -Throw
      } finally { $client.Dispose() }
    }

    It 'closes the port when the launcher process is killed' {
      $portFile = Join-Path $TestDrive 'launcher-port.txt'
      $launcher = Join-Path $TestDrive 'launcher.ps1'
      Set-Content -LiteralPath $launcher -Value @"
. '$((Resolve-Path (Join-Path $PSScriptRoot '..\..\private\Import-AceOutpostCodexApiGatewayType.ps1')).Path)'
Import-AceOutpostCodexApiGatewayType
`$gateway = [ATAP.Utilities.PowerShell.AceOutpostCodexApiGateway]::new($($script:upstream.Port), 'test-user:test-secret', '$($script:rootPem)', '$($script:rootSha256)',
  '$($script:key)', '$($script:keySha256)', 'org-test', 'proj_test', '', [string[]]@('model-a'), [string[]]@('default'), [string[]]@())
`$gateway.Start()
[System.IO.File]::WriteAllText('$portFile.part', "`$(`$gateway.LocalPort)")
[System.IO.File]::Move('$portFile.part', '$portFile')
Start-Sleep -Seconds 60
"@
      $process = Start-Process -FilePath $script:pwshPath -WindowStyle Hidden -PassThru -ArgumentList '-NoLogo', '-NonInteractive', '-File', "`"$launcher`""
      $script:processes.Add($process)
      Wait-Until { Test-Path -LiteralPath $portFile } 45 | Should -BeTrue
      $port = [int][System.IO.File]::ReadAllText($portFile)
      Test-PortOpen $port | Should -BeTrue
      $process.Kill()
      $process.WaitForExit()
      Test-PortOpen $port | Should -BeFalse
    }
  }
}
