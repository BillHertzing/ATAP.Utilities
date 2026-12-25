#if AIPROXY_SQLITE_PINNED && AIPROXY_INTERNALS_VISIBLE
using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Data.Common;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Net.Sockets;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using ATAP.Utilities.BoltOnFoundation;
using ATAP.Utilities.BoltOns.AIProxy.UnitTests.TestSupport;
using FluentAssertions;
using Microsoft.Extensions.Logging;
using Titanium.Web.Proxy;
using Titanium.Web.Proxy.Models;
using Xunit;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests.Sqlite;

/// <summary>
/// The account check of Codex Desktop carries the ChatGPT sign-in. With capture on, it goes through the real proxy library
/// unchanged, and nothing of it reaches the store files or the log. All values are invented and stay on localhost.
/// </summary>
public sealed class AccountCheckStorageTests : IDisposable
{
    private const string AccountPath = "/backend-api/accounts/check/v4-2023-04-27";
    private const string Token = "fixture-account-token-7Q2M9X";
    private const string Cookie = "fixture-session-cookie-4T8K1Z";
    private const string AccountAnswer = """{"accounts":{"default":{"account":{"name":"fixture-account-name-3W6P5R"}}}}""";
    private const string StoredPrompt = "synthetic stored prompt";
    private static readonly AiProxyCaptureSettings Active = new(Guid.Parse("10000000-0000-0000-0000-000000000126"));

    private readonly SqliteScratch scratch = new();

    public void Dispose() => scratch.Dispose();

    [Fact]
    public async Task AccountCheck_IsForwardedUnchanged_AndNothingOfItIsStoredOrLogged()
    {
        AceOutpostProxyRoutePolicy.LoadEmbedded().TryMatchProvider("codex", "https://chatgpt.com" + AccountPath,
            ProxyRequestMethod.Get, ProxyRequestTransport.Http, 0, null, out var account).Should().BeTrue("the account check is forwarded");
        var conversation = new ProxyRouteMatch("anthropic", "/v1/messages", "Conversation");
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(30));
        var log = new RecordingLogger();
        using var diagnostics = new AiProxyCaptureDiagnostics(log, TimeProvider.System);
        var consent = TestConsent.Yes;
        var observer = new AiProxyCaptureObserver(AiProxyAdmissionLifecycle.CaptureMaximumBytes, 8, 8,
            AiProxyCaptureSettings.Observes, consent, diagnostics);
        var store = new StoreFactory(scratch);
        // One connection stays open, so SQLite keeps its side files until they have been read below.
        using var held = scratch.Open(StoreFactory.Name);
        SqliteScratch.ApplyLineage(held);
        var consumer = new AiProxyCaptureConsumer(observer.Completed, store, Active, consent, log, diagnostics: diagnostics);
        var writing = consumer.RunAsync(timeout.Token);

        using var origin = new TcpListener(IPAddress.Loopback, 0);
        origin.Start();
        using var stopOrigin = CancellationTokenSource.CreateLinkedTokenSource(timeout.Token);
        var received = new ConcurrentQueue<string>();
        var serving = AcceptAsync(origin, received, stopOrigin.Token);
        using var server = new ProxyServer(userTrustRootCertificate: false, machineTrustRootCertificate: false);
        server.BlockPrivateNetworkDestinations = false;
        server.ForwardToUpstreamGateway = false;
        // The product's own values.
        server.EnableConnectionPool = false;
        server.EnableTcpServerConnectionPrefetch = false;
        server.NetworkFailureRetryAttempts = 0;
        server.OriginHttpVersionPolicy = OriginHttpVersionPolicy.NormalizeToHttp11;
        var admitted = new ConcurrentQueue<bool>();
        server.BeforeRequest += (_, session) =>
        {
            bool isAccount = session.HttpClient.Request.RequestUriString.Contains(AccountPath, StringComparison.Ordinal);
            admitted.Enqueue(observer.Admit(session, isAccount ? "codex" : "claude-desktop", isAccount ? account : conversation));
            return Task.CompletedTask;
        };
        server.OnRequestBodyWrite += (_, args) => { observer.BodyWritten(args, request: true); return Task.CompletedTask; };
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
                UseCookies = false,
            });
            string root = $"http://127.0.0.1:{((IPEndPoint)origin.LocalEndpoint).Port}";

            // Act: the account check, then a conversation with the same sign-in as proof that capture is on.
            string answer = await SendAsync(client, HttpMethod.Get, root + AccountPath, null, timeout.Token);
            await SendAsync(client, HttpMethod.Post, root + "/v1/messages",
                "{\"model\":\"fixture\",\"messages\":[{\"role\":\"user\",\"content\":\"" + StoredPrompt + "\"}]}", timeout.Token);
            while (consumer.Captured + consumer.Failed == 0)
            {
                await Task.Delay(20, timeout.Token);
            }

            // Assert: forwarded unchanged.
            answer.Should().Be(AccountAnswer);
            received.Should().HaveCount(2);
            string sent = received.First();
            sent.Should().StartWith($"GET {AccountPath} HTTP/1.1\r\n");
            sent.Should().Contain($"\r\nAuthorization: Bearer {Token}\r\n").And.Contain($"\r\nCookie: session={Cookie}\r\n");

            // Assert: only the conversation is recorded.
            admitted.Should().Equal(false, true);
            consumer.Captured.Should().Be(1);
            consumer.Failed.Should().Be(0);
            SqliteScratch.Scalar(held, "SELECT count(*) FROM AISupervisorExchange").Should().Be(1L);
            SqliteScratch.Scalar(held, "SELECT EndpointClassification FROM AISupervisorExchange").Should().Be("Conversation:/v1/messages");
            string files = ReadStoreFiles();
            files.Should().Contain(StoredPrompt, "otherwise this search would prove nothing");
            diagnostics.Flush();
            string logged = string.Join('\n', log.Lines);
            logged.Should().Contain("Other/Http1/RouteExcluded=1", "the count is all that is kept of the account check");
            foreach (string value in new[] { Token, Cookie, "fixture-account-name", "accounts/check" })
            {
                files.Contains(value, StringComparison.OrdinalIgnoreCase).Should().BeFalse("the store must not hold " + value);
                logged.Contains(value, StringComparison.OrdinalIgnoreCase).Should().BeFalse("the log must not hold " + value);
            }
        }
        finally
        {
            server.Stop();
            observer.Stop();
            stopOrigin.Cancel();
            origin.Stop();
            await writing.ConfigureAwait(ConfigureAwaitOptions.SuppressThrowing);
            // The connections end with the server; the assertions above decide the test.
            await serving.ConfigureAwait(ConfigureAwaitOptions.SuppressThrowing);
        }
    }

    // The store and every side file of SQLite, byte for byte.
    private string ReadStoreFiles()
    {
        var text = new StringBuilder();
        foreach (string path in Directory.GetFiles(scratch.Root))
        {
            using var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            using var copy = new MemoryStream();
            file.CopyTo(copy);
            text.Append(Encoding.Latin1.GetString(copy.ToArray()));
        }

        return text.ToString();
    }

    private static async Task<string> SendAsync(HttpClient client, HttpMethod method, string url, string? json, CancellationToken token)
    {
        using var request = new HttpRequestMessage(method, url);
        request.Headers.TryAddWithoutValidation("Authorization", "Bearer " + Token);
        request.Headers.TryAddWithoutValidation("Cookie", "session=" + Cookie);
        if (json is not null)
        {
            request.Content = new StringContent(json, Encoding.UTF8, "application/json");
        }

        using var response = await client.SendAsync(request, token);
        response.StatusCode.Should().Be(HttpStatusCode.OK);
        return await response.Content.ReadAsStringAsync(token);
    }

    private static async Task AcceptAsync(TcpListener origin, ConcurrentQueue<string> received, CancellationToken token)
    {
        var connections = new List<Task>();
        try
        {
            while (true)
            {
                connections.Add(ServeAsync(await origin.AcceptTcpClientAsync(token), received, token));
            }
        }
        finally
        {
            await Task.WhenAll(connections);
        }
    }

    private static async Task ServeAsync(TcpClient accepted, ConcurrentQueue<string> received, CancellationToken token)
    {
        using var client = accepted;
        await using var network = client.GetStream();
        var buffer = new byte[65536];
        string data = "";
        while (true)
        {
            int end;
            while ((end = data.IndexOf("\r\n\r\n", StringComparison.Ordinal)) < 0)
            {
                if (!await FillAsync()) return;
            }

            string header = data[..(end + 4)];
            string? length = header.Split("\r\n").FirstOrDefault(line => line.StartsWith("Content-Length:", StringComparison.OrdinalIgnoreCase));
            int total = end + 4 + (length is null ? 0 : int.Parse(length[15..]));
            while (data.Length < total)
            {
                if (!await FillAsync()) return;
            }

            received.Enqueue(data[..total]);
            data = data[total..];
            string answer = header.StartsWith("GET ", StringComparison.Ordinal) ? AccountAnswer
                : """{"type":"message","id":"msg-1","usage":{"input_tokens":5,"output_tokens":8}}""";
            await network.WriteAsync(Encoding.ASCII.GetBytes(
                $"HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {answer.Length}\r\n\r\n{answer}"), token);
        }

        async Task<bool> FillAsync()
        {
            int read = await network.ReadAsync(buffer, token);
            data += Encoding.ASCII.GetString(buffer, 0, read);
            return read > 0;
        }
    }

    private sealed class StoreFactory(SqliteScratch scratch) : IBoltOnHostFileConnectionFactory
    {
        internal const string Name = "AccountCheck.sqlite";

        public ValueTask<DbConnection> OpenAsync(CancellationToken cancellationToken) =>
            ValueTask.FromResult<DbConnection>(scratch.Open(Name));
    }

    private sealed class RecordingLogger : ILogger
    {
        internal ConcurrentQueue<string> Lines { get; } = new();
        public IDisposable? BeginScope<TState>(TState state) where TState : notnull => null;
        public bool IsEnabled(LogLevel logLevel) => true;
        public void Log<TState>(LogLevel logLevel, EventId eventId, TState state, Exception? exception,
            Func<TState, Exception?, string> formatter) => Lines.Enqueue($"{formatter(state, exception)} {exception}");
    }
}
#endif
