if (-not ('ATAP.Utilities.PowerShell.AceOutpostCodexApiGateway' -as [type])) {
  Add-Type @'
using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Net.Security;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;

namespace ATAP.Utilities.PowerShell
{
    // The loopback endpoint that Codex uses instead of api.openai.com in an API-credit session
    // (Sprint 0017 Task 17.84). Codex never receives the OpenAI key. The gateway adds it to requests
    // from exactly one process and sends them through the selected AceOutpost tier, which meters them.
    //
    // There is one upstream address and one way to reach it. Neither is a parameter, and every
    // failure ends the request: nothing is retried, replayed or sent by another route.
    //
    // The key stays in this process's memory. .NET strings cannot be wiped, so Dispose only drops them.
    public sealed class AceOutpostCodexApiGateway : IDisposable
    {
        public const string Upstream = "https://api.openai.com/v1/responses";
        private const string UpstreamHost = "api.openai.com";
        private const string RequestLine = "POST /v1/responses HTTP/1.1";
        private const int MaximumHeaderBytes = 65536;
        private const int MaximumBodyBytes = 64 * 1024 * 1024;
        private const int MaximumWaitingConnections = 8;
        private const int MaximumConnections = 32;

        private static readonly TimeSpan BindTimeout = TimeSpan.FromSeconds(10);
        private static readonly TimeSpan HeaderTimeout = TimeSpan.FromSeconds(10);
        private static readonly TimeSpan BodyTimeout = TimeSpan.FromSeconds(60);
        private static readonly TimeSpan ConnectTimeout = TimeSpan.FromSeconds(15);
        private static readonly TimeSpan AnswerTimeout = TimeSpan.FromMinutes(10);
        private static readonly Regex SafeToken = new Regex(@"\A[A-Za-z0-9_.\-]{1,128}\z", RegexOptions.CultureInvariant);
        private static readonly Regex HeaderName = new Regex(@"\A[A-Za-z0-9!#$%&'*+.^_`|~\-]+\z", RegexOptions.CultureInvariant);

        // Never copied from the caller: sign-in, account and project choice, cookies, and everything
        // that belongs to one connection only.
        private static readonly HashSet<string> RemovedRequestHeaders = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        {
            "Authorization", "api-key", "x-api-key", "OpenAI-Organization", "OpenAI-Project", "Cookie", "Host", "Forwarded", "Via",
            "Connection", "Keep-Alive", "TE", "Trailer", "Transfer-Encoding", "Upgrade", "Expect", "Accept-Encoding"
        };
        private static readonly string[] RemovedRequestPrefixes = { "Proxy-", "ChatGPT-", "X-Forwarded-", "Content-" };

        private static readonly HashSet<string> ReturnedHeaders = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        {
            "x-request-id", "openai-model", "openai-processing-ms", "openai-version", "retry-after", "retry-after-ms", "x-reasoning-included"
        };

        private readonly int proxyPort;
        private readonly string organizationId;
        private readonly string projectId;
        private readonly string expectedOrganizationHeader;
        private readonly HashSet<string> allowedModels;
        private readonly X509Certificate2Collection trustBundle = new X509Certificate2Collection();
        private readonly TcpListener listener = new TcpListener(IPAddress.Loopback, 0);
        private readonly CancellationTokenSource cancellation = new CancellationTokenSource();
        private readonly TaskCompletionSource<bool> bound = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        private readonly ConcurrentDictionary<int, Task> connections = new ConcurrentDictionary<int, Task>();
        private readonly ConcurrentDictionary<string, int> refusals = new ConcurrentDictionary<string, int>(StringComparer.Ordinal);
        private readonly object gate = new object();
        private readonly HttpClient client;
        private string authorization;
        private string proxyAuthorization;
        private Process allowedProcess;
        private Task acceptLoop;
        private int nextConnectionId;
        private int activeConnections;
        private int waitingConnections;
        private int forwardedRequestCount;
        private int answeredRequestCount;
        private int refusedConnectionCount;
        private int refusedRequestCount;
        private int closed;
        private int disposed;
        private string firstRequestId;
        private string lastRequestId;
        private string observedOrganization;
        private string closeReason;

        // expectedOrganizationHeader is what OpenAI returns in openai-organization. Leave it empty until
        // that value has been seen once; it is then only recorded, not checked.
        public AceOutpostCodexApiGateway(
            int proxyPort, string proxyCredential,
            string trustBundlePath, string rootCertificateSha256,
            string apiKey, string expectedKeySha256,
            string organizationId, string projectId, string expectedOrganizationHeader,
            string[] allowedModels)
        {
            if (proxyPort < 1 || proxyPort > 65535) throw new ArgumentOutOfRangeException(nameof(proxyPort));
            int separator = string.IsNullOrEmpty(proxyCredential) ? -1 : proxyCredential.IndexOf(':');
            if (separator <= 0 || separator == proxyCredential.Length - 1 || proxyCredential.Any(char.IsControl))
            {
                throw new ArgumentException("The proxy credential is not a valid username:secret pair.", nameof(proxyCredential));
            }

            // No part of the key, including its length, may appear in a message.
            if (string.IsNullOrEmpty(apiKey) || apiKey.Length > 1024 || apiKey.Any(c => c < '!' || c > '~'))
            {
                throw new ArgumentException("The API key has an invalid form.", nameof(apiKey));
            }

            byte[] expectedHash = ParseSha256(expectedKeySha256, nameof(expectedKeySha256));
            byte[] keyBytes = Encoding.ASCII.GetBytes(apiKey);
            try
            {
                if (!CryptographicOperations.FixedTimeEquals(SHA256.HashData(keyBytes), expectedHash))
                {
                    throw new ArgumentException("The API key is not the key that the binding file names.", nameof(apiKey));
                }
            }
            finally
            {
                CryptographicOperations.ZeroMemory(keyBytes);
            }

            if (organizationId == null || !SafeToken.IsMatch(organizationId)) throw new ArgumentException("The organization ID is invalid.", nameof(organizationId));
            if (projectId == null || !SafeToken.IsMatch(projectId)) throw new ArgumentException("The project ID is invalid.", nameof(projectId));
            if (allowedModels == null || allowedModels.Length == 0 || allowedModels.Any(m => m == null || !SafeToken.IsMatch(m)))
            {
                throw new ArgumentException("At least one valid model name is required.", nameof(allowedModels));
            }

            this.proxyPort = proxyPort;
            this.organizationId = organizationId;
            this.projectId = projectId;
            this.expectedOrganizationHeader = string.IsNullOrEmpty(expectedOrganizationHeader) ? null : expectedOrganizationHeader;
            this.allowedModels = new HashSet<string>(allowedModels, StringComparer.Ordinal);

            byte[] expectedRoot = ParseSha256(rootCertificateSha256, nameof(rootCertificateSha256));
            trustBundle.ImportFromPem(File.ReadAllText(trustBundlePath));
            if (trustBundle.Count == 0 || !CryptographicOperations.FixedTimeEquals(SHA256.HashData(trustBundle[0].RawData), expectedRoot))
            {
                throw new ArgumentException("The first certificate of the trust bundle is not the pinned interception root.", nameof(trustBundlePath));
            }

            authorization = "Bearer " + apiKey;
            proxyAuthorization = "Basic " + Convert.ToBase64String(Encoding.UTF8.GetBytes(proxyCredential));
            client = CreateClient();
        }

        public int LocalPort { get; private set; }
        // Requests that passed every check, whether or not they reached OpenAI.
        public int ForwardedRequestCount => Volatile.Read(ref forwardedRequestCount);

        // Requests that OpenAI answered, with success or an error.
        public int AnsweredRequestCount => Volatile.Read(ref answeredRequestCount);
        public int RefusedConnectionCount => Volatile.Read(ref refusedConnectionCount);
        public int RefusedRequestCount => Volatile.Read(ref refusedRequestCount);
        public string FirstRequestId => Volatile.Read(ref firstRequestId);
        public string LastRequestId => Volatile.Read(ref lastRequestId);
        public string ObservedOrganization => Volatile.Read(ref observedOrganization);
        public bool IsClosed => Volatile.Read(ref closed) != 0;

        // Disposed, ProcessExited or OrganizationMismatch.
        public string CloseReason => Volatile.Read(ref closeReason);

        // Fixed code -> number of times it was used.
        public IDictionary<string, int> Refusals => new SortedDictionary<string, int>(refusals.ToDictionary(p => p.Key, p => p.Value), StringComparer.Ordinal);

        public void Start()
        {
            ThrowIfClosed();
            if (acceptLoop != null) throw new InvalidOperationException("The gateway has already started.");
            listener.ExclusiveAddressUse = true;
            listener.Start(MaximumWaitingConnections);
            LocalPort = ((IPEndPoint)listener.LocalEndpoint).Port;
            acceptLoop = AcceptLoopAsync();
        }

        // Once only. The open handle keeps Windows from giving the process ID to another process.
        public void BindToProcess(int processId)
        {
            ThrowIfClosed();
            if (processId <= 0) throw new ArgumentOutOfRangeException(nameof(processId));
            lock (gate)
            {
                if (allowedProcess != null) throw new InvalidOperationException("The gateway is already bound to a process.");
                Process process = Process.GetProcessById(processId);
                try
                {
                    _ = process.SafeHandle;
                    if (process.HasExited) throw new InvalidOperationException("The process has already exited.");
                }
                catch
                {
                    process.Dispose();
                    throw;
                }

                allowedProcess = process;
            }

            _ = CloseAfterExitAsync(allowedProcess);
            bound.TrySetResult(true);
        }

        private async Task CloseAfterExitAsync(Process process)
        {
            try
            {
                await process.WaitForExitAsync(cancellation.Token).ConfigureAwait(false);
                Close("ProcessExited");
            }
            catch (OperationCanceledException)
            {
            }
        }

        private async Task AcceptLoopAsync()
        {
            CancellationToken token = cancellation.Token;
            while (!IsClosed)
            {
                TcpClient caller;
                try
                {
                    caller = await listener.AcceptTcpClientAsync(token).ConfigureAwait(false);
                }
                catch (Exception) when (IsClosed)
                {
                    return;
                }
                catch (SocketException)
                {
                    continue;
                }

                int id = Interlocked.Increment(ref nextConnectionId);
                Task task = Task.Run(() => HandleAsync(caller, token));
                connections[id] = task;
                _ = task.ContinueWith(_ => connections.TryRemove(id, out Task ignored), CancellationToken.None, TaskContinuationOptions.ExecuteSynchronously, TaskScheduler.Default);
            }
        }

        private async Task HandleAsync(TcpClient caller, CancellationToken token)
        {
            using (caller)
            {
                int active = Interlocked.Increment(ref activeConnections);
                try
                {
                    if (active > MaximumConnections)
                    {
                        RefuseConnection("TooManyConnections");
                        return;
                    }

                    if (!await WaitForBindingAsync(token).ConfigureAwait(false))
                    {
                        RefuseConnection("NotBound");
                        return;
                    }

                    // The caller is checked before a single byte is read from it.
                    if (!IsAllowedCaller(caller))
                    {
                        RefuseConnection("CallerRefused");
                        return;
                    }

                    caller.NoDelay = true;
                    NetworkStream stream = caller.GetStream();
                    try
                    {
                        await ServeAsync(caller, stream, token).ConfigureAwait(false);
                    }
                    catch (Refusal refusal)
                    {
                        Interlocked.Increment(ref refusedRequestCount);
                        Count(refusal.Code);
                        await AnswerRefusalAsync(caller, stream, refusal, token).ConfigureAwait(false);
                    }
                }
                catch (Exception)
                {
                    // The caller went away or the gateway is closing. Nothing about the request is logged.
                    if (!token.IsCancellationRequested) Count("ConnectionLost");
                }
                finally
                {
                    Interlocked.Decrement(ref activeConnections);
                }
            }
        }

        private async Task<bool> WaitForBindingAsync(CancellationToken token)
        {
            if (bound.Task.IsCompleted) return true;
            int waiting = Interlocked.Increment(ref waitingConnections);
            try
            {
                if (waiting > MaximumWaitingConnections) return false;
                await bound.Task.WaitAsync(BindTimeout, token).ConfigureAwait(false);
                return true;
            }
            catch (TimeoutException)
            {
                return false;
            }
            finally
            {
                Interlocked.Decrement(ref waitingConnections);
            }
        }

        private async Task ServeAsync(TcpClient caller, NetworkStream stream, CancellationToken token)
        {
            string contentType;
            List<KeyValuePair<string, string>> headers;
            byte[] body;
            using (CancellationTokenSource timeout = CancellationTokenSource.CreateLinkedTokenSource(token))
            {
                try
                {
                    timeout.CancelAfter(HeaderTimeout);
                    headers = ParseHead(await ReadHeadAsync(stream, timeout.Token).ConfigureAwait(false));
                    long? length = CheckHeaders(headers, out contentType);
                    timeout.CancelAfter(BodyTimeout);
                    body = length.HasValue
                        ? await ReadExactlyAsync(stream, (int)length.Value, timeout.Token).ConfigureAwait(false)
                        : await ReadChunkedAsync(stream, timeout.Token).ConfigureAwait(false);
                }
                catch (OperationCanceledException) when (!token.IsCancellationRequested)
                {
                    throw new Refusal(408, "RequestTimeout");
                }
            }

            CheckBody(body);
            if (IsClosed) throw new Refusal(403, "GatewayClosed");

            using (CancellationTokenSource request = CancellationTokenSource.CreateLinkedTokenSource(token))
            {
                // If Codex gives up, the upstream request ends too, so that it does not keep spending credits.
                Task watcher = CancelWhenCallerLeavesAsync(stream, request);
                try
                {
                    await ForwardAsync(stream, headers, contentType, body, request, token).ConfigureAwait(false);
                    caller.Client.Shutdown(SocketShutdown.Send);
                }
                finally
                {
                    request.Cancel();
                    await watcher.ConfigureAwait(false);
                }
            }
        }

        private static async Task CancelWhenCallerLeavesAsync(NetworkStream stream, CancellationTokenSource request)
        {
            try
            {
                // One request per connection: more data is as unexpected as a closed connection.
                await stream.ReadAsync(new byte[1].AsMemory(), request.Token).ConfigureAwait(false);
            }
            catch (Exception)
            {
            }

            request.Cancel();
        }

        private async Task ForwardAsync(
            NetworkStream stream, List<KeyValuePair<string, string>> headers, string contentType, byte[] body,
            CancellationTokenSource requestCancellation, CancellationToken gatewayToken)
        {
            HashSet<string> connectionNames = new HashSet<string>(
                headers.Where(h => h.Key.Equals("Connection", StringComparison.OrdinalIgnoreCase)).SelectMany(h => h.Value.Split(',')).Select(v => v.Trim()),
                StringComparer.OrdinalIgnoreCase);

            using (HttpRequestMessage message = new HttpRequestMessage(HttpMethod.Post, Upstream))
            {
                message.Version = HttpVersion.Version11;
                message.VersionPolicy = HttpVersionPolicy.RequestVersionExact;
                message.Content = new ByteArrayContent(body);
                message.Content.Headers.TryAddWithoutValidation("Content-Type", contentType);
                foreach (KeyValuePair<string, string> header in headers)
                {
                    if (RemovedRequestHeaders.Contains(header.Key) || connectionNames.Contains(header.Key) ||
                        RemovedRequestPrefixes.Any(p => header.Key.StartsWith(p, StringComparison.OrdinalIgnoreCase)))
                    {
                        continue;
                    }

                    message.Headers.TryAddWithoutValidation(header.Key, header.Value);
                }

                message.Headers.TryAddWithoutValidation("OpenAI-Organization", organizationId);
                message.Headers.TryAddWithoutValidation("OpenAI-Project", projectId);
                message.Headers.TryAddWithoutValidation("Authorization", authorization);

                HttpResponseMessage answer;
                using (CancellationTokenSource timeout = CancellationTokenSource.CreateLinkedTokenSource(requestCancellation.Token))
                {
                    timeout.CancelAfter(AnswerTimeout);
                    try
                    {
                        Interlocked.Increment(ref forwardedRequestCount);
                        answer = await client.SendAsync(message, HttpCompletionOption.ResponseHeadersRead, timeout.Token).ConfigureAwait(false);
                    }
                    catch (OperationCanceledException) when (!requestCancellation.IsCancellationRequested)
                    {
                        throw new Refusal(504, "UpstreamTimeout");
                    }
                    catch (HttpRequestException)
                    {
                        // The exception text can name certificates or addresses; it is not passed on.
                        throw new Refusal(502, "UpstreamUnavailable");
                    }
                }

                using (answer)
                {
                    CheckAnswer(answer);
                    if (!answer.IsSuccessStatusCode) throw await ReadUpstreamErrorAsync(answer, requestCancellation.Token).ConfigureAwait(false);
                    await RelayAsync(stream, answer, requestCancellation.Token).ConfigureAwait(false);
                }
            }
        }

        private void CheckAnswer(HttpResponseMessage answer)
        {
            Interlocked.Increment(ref answeredRequestCount);
            string requestId = SingleHeader(answer, "x-request-id");
            if (requestId != null && SafeToken.IsMatch(requestId))
            {
                Interlocked.CompareExchange(ref firstRequestId, requestId, null);
                Volatile.Write(ref lastRequestId, requestId);
            }

            string organization = SingleHeader(answer, "openai-organization");
            if (organization != null && SafeToken.IsMatch(organization)) Volatile.Write(ref observedOrganization, organization);

            // Only a successful answer proves which organization was charged, so only that one must name it.
            if (expectedOrganizationHeader != null &&
                (organization != null || answer.IsSuccessStatusCode) &&
                !string.Equals(organization, expectedOrganizationHeader, StringComparison.Ordinal))
            {
                StopAccepting("OrganizationMismatch");
                throw new Refusal(403, "OrganizationMismatch");
            }
        }

        private static async Task<Refusal> ReadUpstreamErrorAsync(HttpResponseMessage answer, CancellationToken token)
        {
            int status = (int)answer.StatusCode;

            // Not 401: that would make Codex try to renew the stored ChatGPT sign-in.
            if (status == 401 || status == 403) return new Refusal(403, "UpstreamAuthRefused");
            if (status < 400) return new Refusal(502, "RedirectRefused");

            // OpenAI's error text can repeat part of a key. Only its short code is passed on.
            string code = null;
            using (CancellationTokenSource timeout = CancellationTokenSource.CreateLinkedTokenSource(token))
            try
            {
                timeout.CancelAfter(HeaderTimeout);
                using (Stream content = await answer.Content.ReadAsStreamAsync(timeout.Token).ConfigureAwait(false))
                {
                    byte[] buffer = new byte[65536];
                    int count = await content.ReadAtLeastAsync(buffer, buffer.Length, false, timeout.Token).ConfigureAwait(false);
                    using (JsonDocument document = JsonDocument.Parse(buffer.AsMemory(0, count)))
                    {
                        if (document.RootElement.ValueKind == JsonValueKind.Object &&
                            document.RootElement.TryGetProperty("error", out JsonElement error) && error.ValueKind == JsonValueKind.Object)
                        {
                            foreach (string name in new[] { "code", "type" })
                            {
                                if (code == null && error.TryGetProperty(name, out JsonElement value) && value.ValueKind == JsonValueKind.String &&
                                    Regex.IsMatch(value.GetString(), @"\A[a-z][a-z_]{0,63}\z", RegexOptions.CultureInvariant))
                                {
                                    code = value.GetString();
                                }
                            }
                        }
                    }
                }
            }
            catch (Exception exception) when (exception is JsonException || exception is IOException || exception is HttpRequestException ||
                (exception is OperationCanceledException && !token.IsCancellationRequested))
            {
            }

            return new Refusal(status, "Upstream" + status.ToString(CultureInfo.InvariantCulture)) { UpstreamCode = code, Headers = PickHeaders(answer) };
        }

        private static async Task RelayAsync(NetworkStream stream, HttpResponseMessage answer, CancellationToken token)
        {
            StringBuilder head = new StringBuilder("HTTP/1.1 ").Append((int)answer.StatusCode).Append(" OK\r\n");
            string contentType = answer.Content.Headers.ContentType == null ? "application/octet-stream" : answer.Content.Headers.ContentType.ToString();
            head.Append("Content-Type: ").Append(contentType).Append("\r\n").Append(PickHeaders(answer));

            // Chunked, so that Codex can tell a complete answer from one that was cut off.
            head.Append("Transfer-Encoding: chunked\r\nConnection: close\r\n\r\n");
            await stream.WriteAsync(Encoding.ASCII.GetBytes(head.ToString()).AsMemory(), token).ConfigureAwait(false);

            byte[] buffer = new byte[16384];
            using (Stream content = await answer.Content.ReadAsStreamAsync(token).ConfigureAwait(false))
            {
                int count;
                while ((count = await content.ReadAsync(buffer.AsMemory(), token).ConfigureAwait(false)) > 0)
                {
                    byte[] size = Encoding.ASCII.GetBytes(count.ToString("x", CultureInfo.InvariantCulture) + "\r\n");
                    byte[] chunk = new byte[size.Length + count + 2];
                    size.CopyTo(chunk, 0);
                    Buffer.BlockCopy(buffer, 0, chunk, size.Length, count);
                    chunk[chunk.Length - 2] = 13;
                    chunk[chunk.Length - 1] = 10;
                    await stream.WriteAsync(chunk.AsMemory(), token).ConfigureAwait(false);
                }
            }

            await stream.WriteAsync(Encoding.ASCII.GetBytes("0\r\n\r\n").AsMemory(), token).ConfigureAwait(false);
        }

        private static string PickHeaders(HttpResponseMessage answer)
        {
            StringBuilder text = new StringBuilder();
            foreach (KeyValuePair<string, IEnumerable<string>> header in answer.Headers)
            {
                if (!ReturnedHeaders.Contains(header.Key) && !header.Key.StartsWith("x-ratelimit-", StringComparison.OrdinalIgnoreCase)) continue;
                string value = string.Join(", ", header.Value);
                if (value.Length <= 256 && value.All(c => c >= ' ' && c <= '~')) text.Append(header.Key).Append(": ").Append(value).Append("\r\n");
            }

            return text.ToString();
        }

        private static string SingleHeader(HttpResponseMessage answer, string name)
        {
            return answer.Headers.TryGetValues(name, out IEnumerable<string> values) ? string.Join(",", values) : null;
        }

        private static async Task AnswerRefusalAsync(TcpClient caller, NetworkStream stream, Refusal refusal, CancellationToken token)
        {
            string text = "The AceOutpost gateway for OpenAI API credits refused this request: " + refusal.Code + ".";
            string body = JsonSerializer.Serialize(new
            {
                error = new { message = text, type = "aceoutpost_gateway", code = refusal.UpstreamCode ?? refusal.Code }
            });
            byte[] answer = Encoding.ASCII.GetBytes(
                "HTTP/1.1 " + refusal.Status.ToString(CultureInfo.InvariantCulture) + " Refused\r\nContent-Type: application/json\r\n" + refusal.Headers +
                "Content-Length: " + body.Length.ToString(CultureInfo.InvariantCulture) + "\r\nConnection: close\r\n\r\n" + body);
            using (CancellationTokenSource timeout = CancellationTokenSource.CreateLinkedTokenSource(token))
            {
                timeout.CancelAfter(TimeSpan.FromSeconds(2));
                await stream.WriteAsync(answer.AsMemory(), timeout.Token).ConfigureAwait(false);
                caller.Client.Shutdown(SocketShutdown.Send);

                // Closing with unread data would reset the connection, and the caller could lose the answer.
                byte[] ignored = new byte[16384];
                while (await stream.ReadAsync(ignored.AsMemory(), timeout.Token).ConfigureAwait(false) > 0)
                {
                }
            }
        }

        private static async Task<string> ReadHeadAsync(NetworkStream stream, CancellationToken token)
        {
            byte[] buffer = new byte[MaximumHeaderBytes];
            for (int count = 0; count < MaximumHeaderBytes;)
            {
                if (await stream.ReadAsync(buffer.AsMemory(count, 1), token).ConfigureAwait(false) == 0) throw new EndOfStreamException();
                count++;
                if (count >= 4 && buffer[count - 4] == 13 && buffer[count - 3] == 10 && buffer[count - 2] == 13 && buffer[count - 1] == 10)
                {
                    return Encoding.Latin1.GetString(buffer, 0, count - 4);
                }
            }

            throw new Refusal(431, "HeadersTooLarge");
        }

        private static List<KeyValuePair<string, string>> ParseHead(string head)
        {
            string[] lines = head.Split("\r\n");
            if (lines[0] != RequestLine) throw new Refusal(403, "PathRefused");
            List<KeyValuePair<string, string>> headers = new List<KeyValuePair<string, string>>();
            foreach (string line in lines.Skip(1))
            {
                int colon = line.IndexOf(':');
                if (colon <= 0 || !HeaderName.IsMatch(line.Substring(0, colon))) throw new Refusal(400, "HeadersInvalid");
                string value = line.Substring(colon + 1).Trim(' ', '\t');
                if (value.Any(c => (c < ' ' && c != '\t') || c > '~')) throw new Refusal(400, "HeadersInvalid");
                headers.Add(new KeyValuePair<string, string>(line.Substring(0, colon), value));
            }

            return headers;
        }

        // Returns the body length, or null for a chunked body.
        private long? CheckHeaders(List<KeyValuePair<string, string>> headers, out string contentType)
        {
            string[] Values(string name) => headers.Where(h => h.Key.Equals(name, StringComparison.OrdinalIgnoreCase)).Select(h => h.Value).ToArray();

            string[] host = Values("Host");
            if (host.Length != 1 || host[0] != "127.0.0.1:" + LocalPort.ToString(CultureInfo.InvariantCulture)) throw new Refusal(400, "HostRefused");
            if (Values("Expect").Length > 0 || Values("Upgrade").Length > 0) throw new Refusal(400, "HeadersInvalid");

            string[] type = Values("Content-Type");
            if (type.Length != 1 || !Regex.IsMatch(type[0], @"\Aapplication/json\s*(;\s*charset=""?utf-8""?\s*)?\z", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant))
            {
                throw new Refusal(415, "ContentTypeRefused");
            }

            contentType = type[0];
            if (Values("Content-Encoding").Any(v => !v.Equals("identity", StringComparison.OrdinalIgnoreCase))) throw new Refusal(415, "EncodingRefused");

            string[] length = Values("Content-Length");
            string[] transfer = Values("Transfer-Encoding");
            if (length.Length + transfer.Length != 1) throw new Refusal(400, "LengthInvalid");
            if (transfer.Length == 1)
            {
                if (!transfer[0].Equals("chunked", StringComparison.OrdinalIgnoreCase)) throw new Refusal(400, "LengthInvalid");
                return null;
            }

            if (!long.TryParse(length[0], NumberStyles.None, CultureInfo.InvariantCulture, out long bytes)) throw new Refusal(400, "LengthInvalid");
            if (bytes > MaximumBodyBytes) throw new Refusal(413, "BodyTooLarge");
            return bytes;
        }

        private void CheckBody(byte[] body)
        {
            string model = null;
            int models = 0;
            try
            {
                using (JsonDocument document = JsonDocument.Parse(body, new JsonDocumentOptions { MaxDepth = 256 }))
                {
                    if (document.RootElement.ValueKind != JsonValueKind.Object) throw new Refusal(400, "BodyInvalid");
                    foreach (JsonProperty property in document.RootElement.EnumerateObject())
                    {
                        if (!property.NameEquals("model")) continue;
                        models++;
                        if (property.Value.ValueKind == JsonValueKind.String) model = property.Value.GetString();
                    }
                }
            }
            catch (Exception exception) when (exception is JsonException || exception is InvalidOperationException)
            {
                throw new Refusal(400, "BodyInvalid");
            }

            // A repeated name could be read differently here and at OpenAI.
            if (models != 1 || model == null || !allowedModels.Contains(model)) throw new Refusal(403, "ModelRefused");
        }

        private static async Task<byte[]> ReadExactlyAsync(Stream stream, int count, CancellationToken token)
        {
            byte[] buffer = new byte[count];
            await stream.ReadExactlyAsync(buffer.AsMemory(), token).ConfigureAwait(false);
            return buffer;
        }

        private static async Task<byte[]> ReadChunkedAsync(Stream stream, CancellationToken token)
        {
            using (MemoryStream all = new MemoryStream())
            {
                while (true)
                {
                    string line = await ReadLineAsync(stream, token).ConfigureAwait(false);
                    if (line.Length > 8 || !int.TryParse(line, NumberStyles.AllowHexSpecifier, CultureInfo.InvariantCulture, out int size) || size < 0)
                    {
                        throw new Refusal(400, "LengthInvalid");
                    }

                    if (all.Length + size > MaximumBodyBytes) throw new Refusal(413, "BodyTooLarge");
                    if (size > 0) all.Write(await ReadExactlyAsync(stream, size, token).ConfigureAwait(false));

                    // Also after the last chunk: trailers are not accepted.
                    if ((await ReadLineAsync(stream, token).ConfigureAwait(false)).Length != 0) throw new Refusal(400, "LengthInvalid");
                    if (size == 0) return all.ToArray();
                }
            }
        }

        private static async Task<string> ReadLineAsync(Stream stream, CancellationToken token)
        {
            StringBuilder line = new StringBuilder();
            byte[] one = new byte[1];
            while (line.Length < 64)
            {
                await stream.ReadExactlyAsync(one.AsMemory(), token).ConfigureAwait(false);
                line.Append((char)one[0]);
                if (one[0] == 10)
                {
                    if (line.Length < 2 || line[line.Length - 2] != '\r') break;
                    return line.ToString(0, line.Length - 2);
                }
            }

            throw new Refusal(400, "LengthInvalid");
        }

        private HttpClient CreateClient()
        {
            SocketsHttpHandler handler = new SocketsHttpHandler
            {
                UseProxy = false,
                AllowAutoRedirect = false,
                UseCookies = false,
                Credentials = null,
                AutomaticDecompression = DecompressionMethods.None,
                ActivityHeadersPropagator = null,
                ConnectTimeout = ConnectTimeout,
                PooledConnectionLifetime = TimeSpan.Zero, // a new connection per request, so nothing is replayed
                ConnectCallback = ConnectThroughAceOutpostAsync
            };
            X509ChainPolicy policy = new X509ChainPolicy
            {
                TrustMode = X509ChainTrustMode.CustomRootTrust,
                RevocationMode = X509RevocationMode.NoCheck,
                DisableCertificateDownloads = true
            };
            policy.CustomTrustStore.Add(trustBundle[0]);
            policy.ExtraStore.AddRange(trustBundle);
            handler.SslOptions = new SslClientAuthenticationOptions { TargetHost = UpstreamHost, CertificateChainPolicy = policy };
            return new HttpClient(handler, true) { Timeout = Timeout.InfiniteTimeSpan };
        }

        // The only outgoing connection: this computer's AceOutpost listener, asked for api.openai.com.
        private async ValueTask<Stream> ConnectThroughAceOutpostAsync(SocketsHttpConnectionContext context, CancellationToken token)
        {
            Socket socket = new Socket(AddressFamily.InterNetwork, SocketType.Stream, ProtocolType.Tcp) { NoDelay = true };
            try
            {
                await socket.ConnectAsync(IPAddress.Loopback, proxyPort, token).ConfigureAwait(false);
                NetworkStream stream = new NetworkStream(socket, true);
                string credential = proxyAuthorization ?? throw new ObjectDisposedException(nameof(AceOutpostCodexApiGateway));
                await stream.WriteAsync(Encoding.ASCII.GetBytes(
                    "CONNECT " + UpstreamHost + ":443 HTTP/1.1\r\nHost: " + UpstreamHost + ":443\r\nProxy-Authorization: " + credential + "\r\n\r\n").AsMemory(), token).ConfigureAwait(false);
                string head = await ReadHeadAsync(stream, token).ConfigureAwait(false);
                if (!Regex.IsMatch(head, @"\AHTTP/1\.[01] 200( |\r|\z)", RegexOptions.CultureInvariant)) throw new IOException("AceOutpost refused the connection.");
                return stream;
            }
            catch (Refusal)
            {
                socket.Dispose();
                throw new IOException("AceOutpost sent an invalid answer.");
            }
            catch
            {
                socket.Dispose();
                throw;
            }
        }

        // Both addresses, both ports, exactly the bound process, and still running. A program that Codex
        // starts has another process ID and is refused.
        private bool IsAllowedCaller(TcpClient caller)
        {
            IPEndPoint remote = caller.Client.RemoteEndPoint as IPEndPoint;
            IPEndPoint local = caller.Client.LocalEndPoint as IPEndPoint;
            Process process = allowedProcess;
            if (remote == null || local == null || process == null) return false;
            int owner = FindOwner(remote, local);
            return owner > 0 && owner == process.Id && !process.HasExited;
        }

        private static int FindOwner(IPEndPoint callerEnd, IPEndPoint gatewayEnd)
        {
            const uint InsufficientBuffer = 122;
            uint callerAddress = BitConverter.ToUInt32(callerEnd.Address.GetAddressBytes(), 0);
            uint gatewayAddress = BitConverter.ToUInt32(gatewayEnd.Address.GetAddressBytes(), 0);
            int size = 65536;
            for (int attempt = 0; attempt < 5; attempt++)
            {
                IntPtr buffer = Marshal.AllocHGlobal(size);
                try
                {
                    uint result = GetExtendedTcpTable(buffer, ref size, false, 2, 5, 0);
                    if (result == InsufficientBuffer)
                    {
                        size += 16384; // the table can grow between two calls
                        continue;
                    }

                    if (result != 0) return 0;
                    int count = Marshal.ReadInt32(buffer);
                    for (int index = 0; index < count; index++)
                    {
                        TcpRow row = Marshal.PtrToStructure<TcpRow>(IntPtr.Add(buffer, 4 + index * Marshal.SizeOf<TcpRow>()));
                        if (row.LocalAddress == callerAddress && row.RemoteAddress == gatewayAddress &&
                            HostPort(row.LocalPort) == callerEnd.Port && HostPort(row.RemotePort) == gatewayEnd.Port)
                        {
                            return unchecked((int)row.ProcessId);
                        }
                    }

                    return 0;
                }
                finally
                {
                    Marshal.FreeHGlobal(buffer);
                }
            }

            return 0;
        }

        private static int HostPort(uint value) => (int)(((value & 0xFF) << 8) | ((value >> 8) & 0xFF));

        private static byte[] ParseSha256(string text, string name)
        {
            if (text == null || !Regex.IsMatch(text, @"\A[0-9A-Fa-f]{64}\z", RegexOptions.CultureInvariant)) throw new ArgumentException("Not a SHA-256 value.", name);
            return Convert.FromHexString(text);
        }

        private void Count(string code) => refusals.AddOrUpdate(code, 1, (key, value) => value + 1);

        private void RefuseConnection(string code)
        {
            Interlocked.Increment(ref refusedConnectionCount);
            Count(code);
        }

        private void ThrowIfClosed()
        {
            if (IsClosed) throw new ObjectDisposedException(nameof(AceOutpostCodexApiGateway));
        }

        // New connections are no longer possible. Requests that are already running end by themselves.
        private bool StopAccepting(string reason)
        {
            if (Interlocked.Exchange(ref closed, 1) != 0) return false;
            Volatile.Write(ref closeReason, reason);
            listener.Stop();
            return true;
        }

        private void Close(string reason)
        {
            StopAccepting(reason);
            cancellation.Cancel();
        }

        public void Dispose()
        {
            if (Interlocked.Exchange(ref disposed, 1) != 0) return;
            Close("Disposed");
            try
            {
                Task.WaitAll(connections.Values.Append(acceptLoop ?? Task.CompletedTask).ToArray(), TimeSpan.FromSeconds(3));
            }
            catch (AggregateException)
            {
            }

            authorization = null;
            proxyAuthorization = null;
            client.Dispose();
            allowedProcess?.Dispose();
            foreach (X509Certificate2 certificate in trustBundle) certificate.Dispose();
        }

        private sealed class Refusal : Exception
        {
            public Refusal(int status, string code) : base(code)
            {
                Status = status;
                Code = code;
            }

            public int Status { get; }
            public string Code { get; }
            public string UpstreamCode { get; set; }
            public string Headers { get; set; } = "";
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct TcpRow
        {
            public uint State;
            public uint LocalAddress;
            public uint LocalPort;
            public uint RemoteAddress;
            public uint RemotePort;
            public uint ProcessId;
        }

        [DllImport("iphlpapi.dll")]
        private static extern uint GetExtendedTcpTable(IntPtr table, ref int size, bool order, int family, int tableClass, uint reserved);
    }
}
'@
}
