#if AIPROXY_INTERNALS_VISIBLE
using System;
using System.Collections.Generic;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Net.Sockets;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using ATAP.Utilities.BoltOns.AIProxy.UnitTests.TestSupport;
using Titanium.Web.Proxy;
using Titanium.Web.Proxy.Models;
using Xunit;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests;

/// <summary>
/// A follow-up request on a kept connection, through the real proxy library on localhost. When the connection was idle for
/// a second, Titanium holds a body of at most 64 KiB in memory for replay and raises no body event for it.
/// </summary>
public sealed class ReplayedRequestCaptureTests
{
    private const string Marker = "synthetic follow-up";
    private static readonly ProxyRouteMatch Claude = new("anthropic", "/v1/messages", "Conversation");
    private static readonly AiProxyCaptureSettings Active = new(Guid.Parse("10000000-0000-0000-0000-000000000139"));

    [Theory]
    [InlineData(2_000, 0, null)]
    [InlineData(2_000, 1300, true)]
    [InlineData(64 * 1024, 1300, true)]
    [InlineData(64 * 1024 + 1, 1300, false)]
    public async Task FollowUpRequest_TextAndTokensAreRecorded(int size, int pauseMs, bool? heldForReplay)
    {
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(30));
        var observer = new AiProxyCaptureObserver(AiProxyAdmissionLifecycle.CaptureMaximumBytes, 8, 8,
            AiProxyCaptureSettings.Observes, TestConsent.Yes);
        using var origin = new TcpListener(IPAddress.Loopback, 0);
        origin.Start();
        var received = new List<byte[]>();
        var serving = ServeAsync(origin, received, timeout.Token);
        using var server = new ProxyServer(userTrustRootCertificate: false, machineTrustRootCertificate: false);
        server.BlockPrivateNetworkDestinations = false;
        server.ForwardToUpstreamGateway = false;
        // The product's own values.
        server.EnableConnectionPool = false;
        server.EnableTcpServerConnectionPrefetch = false;
        server.NetworkFailureRetryAttempts = 0;
        server.OriginHttpVersionPolicy = OriginHttpVersionPolicy.NormalizeToHttp11;
        int bodyEvents = 0;
        server.BeforeRequest += (_, session) => { observer.Admit(session, "claude-desktop", Claude); return Task.CompletedTask; };
        server.OnRequestBodyWrite += (_, args) =>
        {
            Interlocked.Increment(ref bodyEvents);
            observer.BodyWritten(args, request: true);
            return Task.CompletedTask;
        };
        server.OnResponseBodyWrite += (_, args) => { observer.BodyWritten(args, request: false); return Task.CompletedTask; };
        server.AfterResponse += (_, session) => { observer.CompleteHttp(session); return Task.CompletedTask; };
        var endPoint = new ExplicitProxyEndPoint(IPAddress.Loopback, 0, decryptSsl: false);
        server.AddEndPoint(endPoint);
        server.Start(changeSystemProxySettings: false);
        try
        {
            using var client = new HttpClient(new SocketsHttpHandler
            {
                Proxy = new WebProxy($"http://127.0.0.1:{endPoint.Port}", BypassOnLocal: false),
                MaxConnectionsPerServer = 1,
            });
            string url = $"http://127.0.0.1:{((IPEndPoint)origin.LocalEndpoint).Port}/v1/messages";
            await PostAsync(client, url, Body(5_000), timeout.Token);
            Assert.Equal("Stored", (await observer.Completed.ReadAsync(timeout.Token)).Request.Status);
            await Task.Delay(pauseMs, timeout.Token);
            Interlocked.Exchange(ref bodyEvents, 0);
            await PostAsync(client, url, Body(size), timeout.Token);
            var second = await observer.Completed.ReadAsync(timeout.Token);

            // The provider gets exactly the bytes of both requests on one connection, and the library takes the expected path.
            Assert.Equal(2, received.Count);
            Assert.Equal(Body(5_000), received[0]);
            Assert.Equal(Body(size), received[1]);
            // Without a pause the path depends on the speed of the machine.
            Assert.Equal(heldForReplay ?? Volatile.Read(ref bodyEvents) == 0, Volatile.Read(ref bodyEvents) == 0);
            Assert.Equal("Stored", second.Request.Status);
            Assert.Equal(size, second.Request.ObservedBytes);
            Assert.Equal(Body(size), Assert.Single(second.Request.Messages));
            Assert.Equal(Marker, AiProxyCaptureMapper.Map(second, Active, DateTimeOffset.UtcNow).Prompt!.SanitizedPrompt);
            Assert.Equal("Complete", second.Usage!.AvailabilityCode);
        }
        finally
        {
            server.Stop();
            origin.Stop();
            try
            {
                await serving;
            }
            catch (Exception)
            {
                // The connection ends with the server; the assertions above decide the test.
            }
        }
    }

    private static byte[] Body(int size)
    {
        string head = "{\"model\":\"fixture\",\"messages\":[{\"role\":\"user\",\"content\":\"" + Marker + "\"}],\"pad\":\"";
        return Encoding.UTF8.GetBytes(head + new string('x', size - head.Length - 2) + "\"}");
    }

    private static async Task PostAsync(HttpClient client, string url, byte[] body, CancellationToken token)
    {
        using var content = new ByteArrayContent(body);
        content.Headers.ContentType = new("application/json");
        using var response = await client.PostAsync(url, content, token);
        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        await response.Content.ReadAsByteArrayAsync(token);
    }

    // Accepts one connection only, so a second connection would make the test fail.
    private static async Task ServeAsync(TcpListener origin, List<byte[]> received, CancellationToken token)
    {
        using var client = await origin.AcceptTcpClientAsync(token);
        await using var network = client.GetStream();
        var data = new List<byte>();
        var buffer = new byte[65536];
        while (true)
        {
            int end;
            while ((end = Encoding.ASCII.GetString(data.ToArray()).IndexOf("\r\n\r\n", StringComparison.Ordinal)) < 0)
            {
                if (!await FillAsync()) return;
            }

            string header = Encoding.ASCII.GetString(data.ToArray(), 0, end);
            int length = int.Parse(header.Split("\r\n")
                .First(line => line.StartsWith("Content-Length:", StringComparison.OrdinalIgnoreCase))[15..]);
            while (data.Count < end + 4 + length)
            {
                if (!await FillAsync()) return;
            }

            received.Add(data.GetRange(end + 4, length).ToArray());
            data.RemoveRange(0, end + 4 + length);
            const string answer = """{"type":"message","id":"msg-1","usage":{"input_tokens":5,"output_tokens":8,"cache_read_input_tokens":2}}""";
            await network.WriteAsync(Encoding.ASCII.GetBytes(
                $"HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {answer.Length}\r\n\r\n{answer}"), token);
        }

        async Task<bool> FillAsync()
        {
            int read = await network.ReadAsync(buffer, token);
            data.AddRange(buffer[..read]);
            return read > 0;
        }
    }
}
#endif
