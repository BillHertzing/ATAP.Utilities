function Import-AceOutpostCodexApiGatewayType {
  <#
  .SYNOPSIS
    Compiles the C# type of the private OpenAI gateway for API-credit Codex sessions.
  .DESCRIPTION
    Call this just before a gateway is created. The type is not in lib, whose types are compiled at
    every import of the module: it needs .NET 10 (JsonDocumentOptions.AllowDuplicateProperties), and on
    an older PowerShell the import would fail for users who never start a gateway.

    A second call in the same process does nothing.
  .OUTPUTS
    None. Afterwards [ATAP.Utilities.PowerShell.AceOutpostCodexApiGateway] exists.
  #>
  [CmdletBinding()]
  [OutputType([void])]
  param()

  begin {
    $fn = 'Import-AceOutpostCodexApiGatewayType'
    $mn = 'ATAP.Utilities.PowerShell'
  }

  process {
    if ('ATAP.Utilities.PowerShell.AceOutpostCodexApiGateway' -as [type]) { return }
    if ($PSVersionTable.PSVersion -lt '7.6') {
      throw "An API-credit Codex session needs PowerShell 7.6 or later. This is PowerShell $($PSVersionTable.PSVersion)."
    }

    Add-Type -ErrorAction Stop -TypeDefinition @'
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

        // Everything below that can choose a model, a price or a tool run by OpenAI is a list of what is
        // accepted. The marks name the evidence. None of it has been seen in a real OpenAI request yet;
        // the first one must confirm it (Design-Step6-Tier-And-Tools-V2.md):
        //   [T3]  sent by real Codex 0.179.0 to a stand-in
        //   [SRC] read in the source of Codex 0.179.0
        //   [DOC] OpenAI's API reference, 2026-12-23
        //   [REV] read by the reviewer of the design
        private static readonly HashSet<string> AllowedRequestHeaders = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        {
            // [T3]
            "Accept", "User-Agent", "originator", "session-id", "thread-id", "x-client-request-id", "x-codex-beta-features", "x-codex-exclude",
            "x-codex-exclude-stream-fields", "x-codex-turn-metadata", "x-codex-window-id", "x-openai-internal-codex-responses-lite"
        };

        // Set by the gateway itself or valid for one connection only, so leaving them out is not worth a record.
        private static readonly HashSet<string> OwnRequestHeaders = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        {
            "Host", "Connection", "Content-Type", "Content-Length", "Content-Encoding", "Transfer-Encoding", "Accept-Encoding"
        };

        // [SRC] ResponsesApiRequest, without access_programs.
        private static readonly HashSet<string> AllowedFields = new HashSet<string>(StringComparer.Ordinal)
        {
            "model", "stream", "service_tier", "input", "tools", "tool_choice", "parallel_tool_calls", "reasoning", "store", "stream_options",
            "include", "prompt_cache_key", "prompt_cache_options", "text", "client_metadata", "request_country"
        };
        private static readonly string[] AllowedReasoningFields = { "effort", "summary", "context" }; // [SRC]
        // [SRC] ResponseItem, all 17 types.
        private static readonly HashSet<string> AllowedItemTypes = new HashSet<string>(StringComparer.Ordinal)
        {
            "additional_tools", "message", "agent_message", "reasoning", "local_shell_call", "function_call", "function_call_output",
            "tool_search_call", "tool_search_output", "custom_tool_call", "custom_tool_call_output", "web_search_call",
            "image_generation_call", "compaction", "configuration_update", "compaction_trigger", "context_compaction"
        };
        private static readonly string[] ItemTypesWithTools = { "additional_tools", "tool_search_output" }; // [SRC]
        private static readonly string[] AllowedUpdateFields = { "type", "id", "reasoning" }; // [SRC]
        private static readonly string[] AllowedUpdateReasoningFields = { "effort" }; // [SRC]
        private static readonly string[] AllowedToolChoices = { "auto", "none", "required" }; // [DOC]; Codex sends auto [SRC]
        private const string AllowedCacheLifetime = "30m"; // [REV] 12h costs twice as much
        private const string StandardTier = "default"; // [DOC]
        private static readonly string[] KnownServiceTiers = { StandardTier, "flex", "priority", "fast", "ultrafast" }; // [DOC]
        private static readonly string[] KnownHostedTools = { "image_generation", "web_search" }; // [DOC]
        private const int MaximumRecordedNames = 32;
        private static readonly Regex PlainName = new Regex(@"\A[a-z0-9_]{1,64}\z", RegexOptions.CultureInvariant);
        private static readonly Regex PlainModelName = new Regex(@"\A[a-z0-9_.\-]{1,64}\z", RegexOptions.CultureInvariant);
        private static readonly Regex PlainHeaderName = new Regex(@"\A[a-z0-9_\-]{1,64}\z", RegexOptions.CultureInvariant);

        private static readonly HashSet<string> ReturnedHeaders = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        {
            "x-request-id", "openai-model", "openai-processing-ms", "openai-version", "retry-after", "retry-after-ms", "x-reasoning-included"
        };

        private readonly int proxyPort;
        private readonly string organizationId;
        private readonly string projectId;
        private readonly string expectedOrganizationHeader;
        private readonly HashSet<string> allowedModels;
        private readonly HashSet<string> allowedServiceTiers;
        private readonly HashSet<string> allowedHostedTools;
        private readonly X509Certificate2Collection trustBundle = new X509Certificate2Collection();
        private readonly TcpListener listener = new TcpListener(IPAddress.Loopback, 0);
        private readonly CancellationTokenSource cancellation = new CancellationTokenSource();
        private readonly TaskCompletionSource<bool> bound = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        private readonly ConcurrentDictionary<int, Task> connections = new ConcurrentDictionary<int, Task>();
        private readonly ConcurrentDictionary<string, int> refusals = new ConcurrentDictionary<string, int>(StringComparer.Ordinal);
        private readonly SortedDictionary<string, int> serviceTiers = new SortedDictionary<string, int>(StringComparer.Ordinal);
        private readonly SortedDictionary<string, int> toolTypes = new SortedDictionary<string, int>(StringComparer.Ordinal);
        private readonly SortedDictionary<string, int> refusedValues = new SortedDictionary<string, int>(StringComparer.Ordinal);
        private readonly SortedDictionary<string, int> droppedHeaders = new SortedDictionary<string, int>(StringComparer.Ordinal);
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
            string[] allowedModels, string[] allowedServiceTiers, string[] allowedHostedTools)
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

            if (allowedServiceTiers == null || allowedServiceTiers.Length == 0 || allowedServiceTiers.Any(t => !KnownServiceTiers.Contains(t)))
            {
                throw new ArgumentException("At least one service tier is required, and only known ones are allowed.", nameof(allowedServiceTiers));
            }

            if (allowedHostedTools == null || allowedHostedTools.Any(t => !KnownHostedTools.Contains(t)))
            {
                throw new ArgumentException("Only known tool types are allowed; the list may be empty.", nameof(allowedHostedTools));
            }

            this.proxyPort = proxyPort;
            this.organizationId = organizationId;
            this.projectId = projectId;
            this.expectedOrganizationHeader = string.IsNullOrEmpty(expectedOrganizationHeader) ? null : expectedOrganizationHeader;
            this.allowedModels = new HashSet<string>(allowedModels, StringComparer.Ordinal);
            this.allowedServiceTiers = new HashSet<string>(allowedServiceTiers, StringComparer.Ordinal);
            this.allowedHostedTools = new HashSet<string>(allowedHostedTools, StringComparer.Ordinal);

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

        // The records below hold names and counts, never content. "(other)" stands for a name in an
        // unexpected form, and for every new name once a record is full.

        // Tier that Codex asked for, or "(absent)" -> number of requests, also those refused for their tier
        // or later. A request refused earlier, for its fields, model or store, is not counted.
        public IDictionary<string, int> ServiceTiers => Copy(serviceTiers);

        // Type of each tool that was checked -> number of times. The tool's own name is not recorded.
        public IDictionary<string, int> ToolTypes => Copy(toolTypes);

        // "Refusal code: field, model, tier, item type or tool type" -> number of times.
        public IDictionary<string, int> RefusedValues => Copy(refusedValues);

        // Name of a header that was not passed on -> number of times.
        public IDictionary<string, int> DroppedHeaders => Copy(droppedHeaders);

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
                        if (refusal.Detail != null) Record(refusedValues, refusal.Detail, refusal.Code == "ModelRefused" ? PlainModelName : PlainName, refusal.Code + ": ");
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

            body = CheckBody(body);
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
                    if (AllowedRequestHeaders.Contains(header.Key) && !connectionNames.Contains(header.Key))
                    {
                        message.Headers.TryAddWithoutValidation(header.Key, header.Value);
                    }
                    else if (!OwnRequestHeaders.Contains(header.Key))
                    {
                        Record(droppedHeaders, header.Key.ToLowerInvariant(), PlainHeaderName);
                    }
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

        // Returns the body to send. It differs from the given one only when service_tier was absent.
        private byte[] CheckBody(byte[] body)
        {
            try
            {
                // A repeated name could be read differently here and at OpenAI.
                JsonDocumentOptions options = new JsonDocumentOptions { MaxDepth = 256, AllowDuplicateProperties = false };
                using (JsonDocument document = JsonDocument.Parse(body, options))
                {
                    JsonElement root = document.RootElement;
                    if (root.ValueKind != JsonValueKind.Object) throw new Refusal(400, "BodyInvalid");
                    CheckFields(root, AllowedFields);

                    string model = Text(root, "model");
                    if (model == null || !allowedModels.Contains(model)) throw Refused("ModelRefused", model);

                    // OpenAI stores the session when store is absent.
                    if (!root.TryGetProperty("store", out JsonElement store) || store.ValueKind != JsonValueKind.False) throw Refused("FieldRefused", "store");

                    bool hasTier = CheckServiceTier(root);
                    if (root.TryGetProperty("reasoning", out JsonElement reasoning) && reasoning.ValueKind != JsonValueKind.Null)
                    {
                        CheckObject(reasoning, "reasoning", AllowedReasoningFields);
                    }

                    if (root.TryGetProperty("tool_choice", out JsonElement choice) && !AllowedToolChoices.Contains(Text(choice)))
                    {
                        throw Refused("ToolRefused", "tool_choice");
                    }

                    if (root.TryGetProperty("prompt_cache_options", out JsonElement cache))
                    {
                        CheckObject(cache, "prompt_cache_options", "ttl");
                        if (Text(cache, "ttl") != AllowedCacheLifetime) throw Refused("FieldRefused", "ttl");
                    }

                    if (root.TryGetProperty("tools", out JsonElement tools)) CheckTools(tools, true);
                    if (root.TryGetProperty("input", out JsonElement input)) CheckInput(input);
                    return hasTier ? body : InsertStandardTier(body);
                }
            }
            catch (Exception exception) when (exception is JsonException || exception is InvalidOperationException)
            {
                throw new Refusal(400, "BodyInvalid");
            }
        }

        // An absent tier means the default of the OpenAI project, which can be a dearer one [DOC], and
        // Codex leaves it out when the user chooses the standard tier [SRC].
        private bool CheckServiceTier(JsonElement root)
        {
            bool present = root.TryGetProperty("service_tier", out JsonElement value);
            string tier = present ? Text(value) : StandardTier;
            Record(serviceTiers, present ? tier : "(absent)", PlainName);
            if (tier == null || !allowedServiceTiers.Contains(tier)) throw Refused("ServiceTierRefused", present ? tier : "(absent)");
            return present;
        }

        // Every other byte stays as it was. The name cannot occur twice: it was absent.
        private static byte[] InsertStandardTier(byte[] body)
        {
            int start = Array.IndexOf(body, (byte)'{') + 1;
            int next = start;
            while (body[next] == ' ' || body[next] == '\t' || body[next] == '\r' || body[next] == '\n') next++;
            byte[] field = Encoding.ASCII.GetBytes("\"service_tier\":\"" + StandardTier + "\"" + (body[next] == '}' ? "" : ","));
            byte[] result = new byte[body.Length + field.Length];
            Buffer.BlockCopy(body, 0, result, 0, start);
            field.CopyTo(result, start);
            Buffer.BlockCopy(body, start, result, start + field.Length, body.Length - start);
            return result;
        }

        // With its default model Codex sends its tools here and not in the top-level list [T3]. An unknown
        // type could carry a tool or refer to content that the gateway cannot see. So could an item
        // without a type, which OpenAI accepts [DOC] and Codex never sends [SRC].
        private void CheckInput(JsonElement input)
        {
            if (input.ValueKind == JsonValueKind.String) return;
            if (input.ValueKind != JsonValueKind.Array) throw Refused("FieldRefused", "input");
            foreach (JsonElement item in input.EnumerateArray())
            {
                string type = item.ValueKind == JsonValueKind.Object ? Text(item, "type") : null;
                if (type == null || !AllowedItemTypes.Contains(type)) throw Refused("ItemRefused", type);
                if (type == "configuration_update")
                {
                    if (item.EnumerateObject().Any(p => !AllowedUpdateFields.Contains(p.Name))) throw Refused("ToolRefused", type);
                    if (item.TryGetProperty("reasoning", out JsonElement reasoning)) CheckObject(reasoning, type, AllowedUpdateReasoningFields);
                }

                if (item.TryGetProperty("tools", out JsonElement tools))
                {
                    if (!ItemTypesWithTools.Contains(type)) throw Refused("ToolRefused", type);
                    CheckTools(tools, true);
                }
            }
        }

        // Descriptions and parameter schemas are not searched: a function may have a parameter named model.
        private void CheckTools(JsonElement tools, bool outermost)
        {
            if (tools.ValueKind != JsonValueKind.Array) throw Refused("ToolRefused", "tools");
            foreach (JsonElement tool in tools.EnumerateArray())
            {
                string type = tool.ValueKind == JsonValueKind.Object ? Text(tool, "type") : null;
                Record(toolTypes, type, PlainName);
                if (type == "function" || type == "custom") continue; // run by Codex on this computer

                if (outermost && type == "namespace" && tool.TryGetProperty("tools", out JsonElement members))
                {
                    CheckTools(members, false);
                    continue;
                }

                if (outermost && type == "tool_search" && Text(tool, "execution") == "client") continue; // [SRC]

                if (!outermost || type == null || !allowedHostedTools.Contains(type)) throw Refused("ToolRefused", type);
                if (type == "image_generation") CheckImageModels(tool);
            }
        }

        // Without a name OpenAI chooses an image model itself [DOC].
        private void CheckImageModels(JsonElement tool)
        {
            string model = Text(tool, "model");
            bool allowed = model != null && allowedModels.Contains(model);
            if (allowed && tool.TryGetProperty("svg", out JsonElement svg))
            {
                model = svg.ValueKind == JsonValueKind.Object ? Text(svg, "model") : null;
                allowed = model != null && allowedModels.Contains(model);
            }

            if (!allowed) throw Refused("ToolModelRefused", "image_generation");
        }

        private static void CheckObject(JsonElement value, string name, params string[] allowed)
        {
            if (value.ValueKind != JsonValueKind.Object) throw Refused("FieldRefused", name);
            CheckFields(value, allowed);
        }

        private static void CheckFields(JsonElement value, IEnumerable<string> allowed)
        {
            foreach (JsonProperty property in value.EnumerateObject())
            {
                if (!allowed.Contains(property.Name)) throw Refused("FieldRefused", property.Name);
            }
        }

        private static string Text(JsonElement value) => value.ValueKind == JsonValueKind.String ? value.GetString() : null;

        private static string Text(JsonElement parent, string name) => parent.TryGetProperty(name, out JsonElement value) ? Text(value) : null;

        private static Refusal Refused(string code, string detail) => new Refusal(403, code) { Detail = detail ?? "" };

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

        // A name comes from the caller, so only a short plain one is kept.
        private static void Record(SortedDictionary<string, int> record, string name, Regex form, string prefix = "")
        {
            string key = prefix + (name == "(absent)" || (name != null && form.IsMatch(name)) ? name : "(other)");
            lock (record)
            {
                if (!record.ContainsKey(key) && record.Count >= MaximumRecordedNames) key = "(other)";
                record[key] = record.TryGetValue(key, out int count) ? count + 1 : 1;
            }
        }

        private static IDictionary<string, int> Copy(SortedDictionary<string, int> record)
        {
            lock (record) return new SortedDictionary<string, int>(record, StringComparer.Ordinal);
        }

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
            public string Detail { get; set; } // recorded, not sent to the caller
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
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'The Codex API gateway type is compiled.'
  }

  end {
  }
}
