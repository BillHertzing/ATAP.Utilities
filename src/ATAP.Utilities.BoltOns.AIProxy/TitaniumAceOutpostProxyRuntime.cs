using System;
using System.Linq;
using System.Net;
using System.Threading;
using System.Threading.Tasks;
using Titanium.Web.Proxy;
using Titanium.Web.Proxy.EventArguments;
using Titanium.Web.Proxy.Http;
using Titanium.Web.Proxy.Models;
using Titanium.Web.Proxy.Network;

namespace ATAP.Utilities.BoltOns.AIProxy;

internal sealed class TitaniumAceOutpostProxyRuntime(
    AceOutpostProxyOptions options,
    AceOutpostProxyRoutePolicy policy,
    AceOutpostProxyTrustAdapters trust,
    AiProxyCaptureObserver? captureObserver = null) : IAsyncDisposable
{
    private const string ProxyAuthorization = "Proxy-Authorization";
    private static readonly TimeSpan DrainTimeout = TimeSpan.FromSeconds(2);

    private readonly Lock lifecycleLock = new();
    private (ProxyServer Server, CancellationTokenSource Lifetime)? listener;
    private Task? stopTask;
    private bool disposed;

    internal void Start(CancellationToken cancellationToken)
    {
        lock (lifecycleLock)
        {
            ObjectDisposedException.ThrowIf(disposed, this);
            cancellationToken.ThrowIfCancellationRequested();
            if (listener is not null || stopTask is not null)
            {
                throw new InvalidOperationException("Create a new AI Proxy runtime for each activation.");
            }

            var admitted = trust;
            admitted.ValidateAtActivation();
            var lifetime = new CancellationTokenSource();
            var endPoint = new ExplicitProxyEndPoint(IPAddress.Loopback, options.Port, decryptSsl: true);
            var server = new ProxyServer(userTrustRootCertificate: false, machineTrustRootCertificate: false);
            try
            {
                ConfigureServer(server, admitted);
                server.ProxyBasicAuthenticateFunc = (session, user, password) =>
                    AuthenticateAsync(session, admitted, user, password, lifetime.Token);
                endPoint.BeforeTunnelConnectRequest += (_, session) => AuthorizeConnectAsync(session, admitted, lifetime.Token);
                endPoint.BeforeTunnelConnectResponse += BindClientHelloAsync;
                server.BeforeRequest += (_, session) => AuthorizeRequestAsync(session, admitted, lifetime.Token);
                if (captureObserver is { } observer)
                {
                    server.OnRequestBodyWrite += (_, args) => Observe(() => observer.BodyWritten(args, request: true));
                    server.OnResponseBodyWrite += (_, args) => Observe(() => observer.BodyWritten(args, request: false));
                    server.BeforeResponse += (_, session) => Observe(() => observer.SocketUpgrade(session));
                    server.AfterResponse += (_, session) => Observe(() => observer.CompleteHttp(session));
                }
                server.AddEndPoint(endPoint);
                server.Start(changeSystemProxySettings: false);
                cancellationToken.ThrowIfCancellationRequested();
                listener = (server, lifetime);
            }
            catch
            {
                lifetime.Cancel();
                try { server.Dispose(); }
                finally
                {
                    lifetime.Dispose();
                    ObserveOnly(() => captureObserver?.Stop());
                }
                throw;
            }
        }
    }

    internal Task StopAsync()
    {
        lock (lifecycleLock)
        {
            return StopListener();
        }
    }

    public ValueTask DisposeAsync()
    {
        lock (lifecycleLock)
        {
            disposed = true;
            return new ValueTask(StopListener());
        }
    }

    private void ConfigureServer(ProxyServer server, AceOutpostProxyTrustAdapters admitted)
    {
        server.EnableHttpInterception = true;
        server.EnableHttp2 = true;
        server.EnableRfc8441 = true;
        // Titanium marks both setters experimental even when HTTP/3 is disabled.
#pragma warning disable TWP001
        server.EnableHttp3 = false;
        server.EnableHttpsSvcbDnsDiscovery = false;
#pragma warning restore TWP001
        server.EnableTcpServerConnectionPrefetch = false;
        server.OriginHttpVersionPolicy = OriginHttpVersionPolicy.NormalizeToHttp11;
        server.EnableDecryptFailureBypass = false;
        server.EnableConnectionPool = false;
        server.ForwardToUpstreamGateway = false;
        server.BlockPrivateNetworkDestinations = true;
        server.IgnoreServerCertificateErrors = false;
        server.NetworkFailureRetryAttempts = 0;
        server.ProxyAuthenticationRealm = "AceOutpost";
        server.ProxyAuthenticationSchemes = ["Basic"];
        server.CertificateManager.RootCertificate = admitted.InterceptionCa;
        server.CertificateManager.CertificateEngine = CertificateEngine.DefaultWindows;
        server.CertificateManager.DisableWildCardCertificates = true;
        // Site certificates are issued by the AI Proxy itself, so the CA key can stay in the machine store.
        // The library consults its certificate storage only when saving is on; the issuer stores nothing.
        server.CertificateManager.CertificateStorage = new AiProxyLeafCertificateIssuer(admitted.InterceptionCa);
        server.CertificateManager.SaveFakeCertificates = true;
    }

    // All callers hold lifecycleLock. Concurrent stop and disposal share the same cleanup task.
    private Task StopListener()
    {
        if (listener is { } active)
        {
            listener = null;
            stopTask = StopAndDisposeAsync(active.Server, active.Lifetime);
        }

        return stopTask ?? Task.CompletedTask;
    }

    private async Task StopAndDisposeAsync(ProxyServer server, CancellationTokenSource lifetime)
    {
        try
        {
            server.StopAcceptingNewConnections();
            lifetime.Cancel();
            await server.StopAsync(DrainTimeout).ConfigureAwait(false);
        }
        finally
        {
            try { server.Dispose(); }
            finally
            {
                lifetime.Dispose();
                ObserveOnly(() => captureObserver?.Stop());
            }
        }
    }

    private static Task Observe(Action callback)
    {
        ObserveOnly(callback);
        return Task.CompletedTask;
    }

    private static void ObserveOnly(Action callback)
    {
        try { callback(); }
        catch (Exception) { /* Observer failures must leave forwarding and trust decisions intact. */ }
    }

    private static async Task<bool> AuthenticateAsync(
        SessionEventArgsBase? session,
        AceOutpostProxyTrustAdapters admitted,
        string name,
        string password,
        CancellationToken cancellationToken)
    {
        if (session is null)
        {
            return false;
        }

        try
        {
            var client = await admitted.AuthenticateAsync(name, password, cancellationToken).ConfigureAwait(false);
            session.ClientUserData = client;
            if (client is not null && session is SessionEventArgs request)
            {
                request.HttpClient.Request.Headers.RemoveHeader(ProxyAuthorization);
            }
            return client is not null;
        }
        catch
        {
            session.ClientUserData = null;
            return false;
        }
    }

    private async Task AuthorizeConnectAsync(
        TunnelConnectSessionEventArgs session,
        AceOutpostProxyTrustAdapters admitted,
        CancellationToken cancellationToken)
    {
        session.DenyConnect = true;
        session.EstablishServerConnectionBeforeResponse = false;
        try
        {
            var request = session.HttpClient.Request;
            var authority = request.RequestUriString;
            var headers = request.Headers.GetHeaders(ProxyAuthorization);
            if (headers?.Count != 1)
            {
                var challenge = session.HttpClient.Response;
                challenge.HttpVersion = request.HttpVersion;
                challenge.StatusCode = (int)HttpStatusCode.ProxyAuthenticationRequired;
                challenge.StatusDescription = "Proxy Authentication Required";
                challenge.Headers.AddHeader("Content-Length", "0");
                challenge.Headers.AddHeader("Connection", "close");
                challenge.Headers.AddHeader("Proxy-Authenticate", "Basic realm=\"AceOutpost\"");
                return;
            }

            var client = await admitted.AuthenticateHeaderAsync(headers[0].Value, cancellationToken).ConfigureAwait(false);
            if (client is null)
            {
                return;
            }

            if (policy.IsTunnelAllowed(client, authority))
            {
                session.DecryptSsl = false;
                session.DenyConnect = false;
                return;
            }

            if (!policy.MayInspectConnectAuthority(authority))
            {
                return;
            }

            // Fixed HTTP/1.1 origin translation avoids the native Auto-mode CONNECT ALPN dial.
            // The client can still negotiate HTTP/2 and use RFC 8441 on the per-request bridge.
            session.UpstreamHttpProtocol = UpstreamHttpProtocol.Http11;
            session.AllowHttpProtocolTranslation = true;
            session.UserData = new InterceptedClient(client, authority[..authority.LastIndexOf(':')]);
            session.DenyConnect = false;
        }
        catch
        {
            session.DenyConnect = true;
        }
    }

    private static Task BindClientHelloAsync(object sender, TunnelConnectSessionEventArgs session)
    {
        if (session.UserData is not InterceptedClient intercepted)
        {
            return Task.CompletedTask;
        }

        try
        {
            var hello = session.HttpClient.ConnectRequest?.ClientHelloInfo;
            var names = hello?.Extensions?.Values.Where(extension => extension.Value == 0).Take(2).ToArray();
            if (names is not { Length: 1 } || !string.Equals(names[0].Data, intercepted.Host, StringComparison.Ordinal))
            {
                session.UserData = null;
                session.TerminateSession();
            }
        }
        catch
        {
            session.UserData = null;
            session.TerminateSession();
        }

        return Task.CompletedTask;
    }

    private async Task AuthorizeRequestAsync(
        SessionEventArgs session,
        AceOutpostProxyTrustAdapters admitted,
        CancellationToken cancellationToken)
    {
        try
        {
            var intercepted = session.UserData as InterceptedClient;
            string? client = intercepted?.Name;
            if (session.HttpClient.ConnectRequest is null)
            {
                // For a direct explicit request Titanium runs its own Basic callback after BeforeRequest.
                // Read the inbound header here and keep it until that callback independently checks it.
                var headers = session.HttpClient.Request.Headers.GetHeaders(ProxyAuthorization);
                if (headers is { Count: 1 })
                {
                    client = await admitted.AuthenticateHeaderAsync(headers[0].Value, cancellationToken).ConfigureAwait(false);
                }
            }

            if (client is not null && MayForward(session.HttpClient.Request, intercepted, client, out var route))
            {
                if (intercepted is not null)
                {
                    session.HttpClient.Request.Headers.RemoveHeader(ProxyAuthorization);
                }

                if (captureObserver is { } observer)
                {
                    ObserveOnly(() => PrepareCaptureHandshake(session, client, route, observer));
                }

                return;
            }
        }
        catch
        {
            // Titanium can catch subscriber exceptions. Continue only after an explicit local refusal.
        }

        Reject(session);
    }

    // Called only after the request's authenticated client and complete forwarding policy have matched.
    // WebSocket extensions are optional. Decline the offer for an observed Codex Responses upgrade
    // before Titanium copies request headers to its upstream handshake; never change response headers.
    internal static void PrepareCaptureHandshake(SessionEventArgs session, string client, ProxyRouteMatch route,
        AiProxyCaptureObserver observer)
    {
        if (!observer.Admit(session, client, route))
        {
            return;
        }

        var request = session.HttpClient.Request;
        if (client != "codex" || route.Provider != "openai-chatgpt-websocket" ||
            route.PathFamily != "/backend-api/codex/responses" || route.TrafficClass != "Conversation" ||
            !request.UpgradeToWebSocket)
        {
            return;
        }

        // Titanium removes one matching header per call. Clear duplicate/case-variant offers too.
        bool removed = false;
        while (request.Headers.RemoveHeader("Sec-WebSocket-Extensions"))
        {
            removed = true;
        }

        if (removed)
        {
            observer.RecordExtensionOfferDeclined(session);
        }
    }

    private bool MayForward(Request request, InterceptedClient? intercepted, string client, out ProxyRouteMatch route)
    {
        route = default;

        var rawTarget = request.RequestUriString;
        if (rawTarget is null)
        {
            return false;
        }

        var extendedWebSocket = request.Method == "CONNECT" &&
            string.Equals(request.ExtendedConnectProtocol, "websocket", StringComparison.OrdinalIgnoreCase);
        if (extendedWebSocket)
        {
            // Titanium reports an open RFC 8441 DATA stream as HasBody. The handshake itself
            // has no finite HTTP body. Read the native :authority via Url, without a Host override.
            var length = request.Headers.GetHeaders("Content-Length");
            if (intercepted is null || request.HttpVersion != HttpVersion.Version20 || !request.IsHttps ||
                !rawTarget.StartsWith('/') || request.Headers.GetHeaders("Host") is { Count: > 0 } ||
                request.Headers.GetHeaders("Transfer-Encoding") is { Count: > 0 } ||
                (length is { Count: > 0 } && (length.Count != 1 || length[0].Value != "0")))
            {
                return false;
            }
        }

        var target = extendedWebSocket ? request.Url :
            intercepted is not null && rawTarget.StartsWith('/') ? $"https://{intercepted.Host}{rawTarget}" : rawTarget;
        if (!Uri.TryCreate(target, UriKind.Absolute, out var uri) ||
            (intercepted is not null && uri.Host != intercepted.Host) ||
            request.Headers.GetHeaders("Host") is { Count: > 1 })
        {
            return false;
        }

        if (request.Headers.GetFirstHeader("Host") is { } host && host.Value != uri.Host && host.Value != $"{uri.Host}:443")
        {
            return false;
        }

        var method = request.Method switch
        {
            "GET" => ProxyRequestMethod.Get,
            "POST" => ProxyRequestMethod.Post,
            "PUT" => ProxyRequestMethod.Put,
            "CONNECT" when extendedWebSocket => ProxyRequestMethod.Connect,
            _ => (ProxyRequestMethod?)null,
        };
        var transport = request.UpgradeToWebSocket
            ? ProxyRequestTransport.WebSocket
            : ProxyRequestTransport.Http;
        var bodyBytes = !extendedWebSocket && request.HasBody ? Math.Max(1, request.ContentLength) : 0;
        return method is { } allowedMethod &&
               policy.TryMatchProvider(client, target, allowedMethod, transport, bodyBytes, null, out route);
    }

    private static void Reject(SessionEventArgs session)
    {
        try
        {
            var response = ProxyResults.WithStatus(HttpStatusCode.Forbidden);
            response.Headers.AddHeader("Connection", "close");
            session.Respond(response, closeServerConnection: true);
        }
        catch
        {
            session.TerminateSession();
        }
    }

    private sealed record InterceptedClient(string Name, string Host);
}
