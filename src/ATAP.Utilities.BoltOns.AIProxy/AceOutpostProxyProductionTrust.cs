using System;
using System.Collections.Generic;
using System.Linq;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using ATAP.Utilities.Secrets;
using ATAP.Utilities.Secrets.BitwardenSecretsManager;
using ATAP.Utilities.Secrets.BitwardenSecretsManager.Windows;
using Microsoft.Extensions.DependencyInjection;

namespace ATAP.Utilities.BoltOns.AIProxy;

internal interface IAceOutpostProxyTrustAdmission
{
    ValueTask<ProxyTrustResult> AcquireAsync(string releaseVersion, CancellationToken cancellationToken);
}

internal sealed record ProxyTrustResult(
    ProxyOwnedTrust? Trust,
    string ReasonCode,
    string[] ClientStatus,
    bool CaChallengeVerified);

internal sealed class ProxyOwnedTrust(
    AceOutpostProxyTrustAdapters adapters,
    IAsyncDisposable resources) : IAsyncDisposable
{
    internal AceOutpostProxyTrustAdapters Adapters { get; } = adapters;

    public ValueTask DisposeAsync() => resources.DisposeAsync();
}

internal sealed class AceOutpostProxyProductionTrust : IAceOutpostProxyTrustAdmission
{
    private static readonly TimeSpan AdmissionTimeout = TimeSpan.FromSeconds(24);

    public async ValueTask<ProxyTrustResult> AcquireAsync(string releaseVersion, CancellationToken cancellationToken)
    {
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        deadline.CancelAfter(AdmissionTimeout);
        string[] statuses = ["SKIP", "SKIP", "SKIP"];
        var phase = "BINDING_INVALID";
        ProductCredentials? credentials = null;
        X509Certificate2? certificate = null;
        try
        {
            deadline.Token.ThrowIfCancellationRequested();
            var binding = AceOutpostProxyProductionBinding.ReadProtected(releaseVersion);

            phase = "CREDENTIAL_UNAVAILABLE";
            credentials = new ProductCredentials(binding);
            await credentials.PrimeAsync(statuses, deadline.Token).ConfigureAwait(false);

            phase = "CA_UNAVAILABLE";
            deadline.Token.ThrowIfCancellationRequested();
            certificate = AcquireBoundCa(binding);
            var adapters = new AceOutpostProxyTrustAdapters(credentials, certificate);
            adapters.ValidateAtActivation();
            VerifySigningChallenge(certificate);
            deadline.Token.ThrowIfCancellationRequested();

            var owner = new ProductionResources(credentials, certificate);
            credentials = null;
            certificate = null;
            return new ProxyTrustResult(new ProxyOwnedTrust(adapters, owner), "OK", statuses, true);
        }
        catch (OperationCanceledException)
        {
            return new ProxyTrustResult(null, cancellationToken.IsCancellationRequested ? "CANCELED" : "TIMEOUT", statuses, false);
        }
        catch
        {
            return new ProxyTrustResult(null, phase, statuses, false);
        }
        finally
        {
            try
            {
                if (credentials is not null)
                {
                    await credentials.DisposeAsync().ConfigureAwait(false);
                }
            }
            finally
            {
                certificate?.Dispose();
            }
        }
    }

    private static X509Certificate2 AcquireBoundCa(AceOutpostProxyProductionBinding binding)
    {
        // The key stays in the machine store; the service account reads it through the key's ACL.
        using var store = new X509Store(StoreName.My, StoreLocation.LocalMachine);
        store.Open(OpenFlags.ReadOnly | OpenFlags.OpenExistingOnly);
        var certificates = store.Certificates;
        try
        {
            var matches = certificates.Cast<X509Certificate2>().Where(certificate =>
                string.Equals(certificate.Thumbprint, binding.CaThumbprint, StringComparison.Ordinal)).ToArray();
            if (matches.Length != 1)
            {
                throw new CryptographicException("The bound AI Proxy CA identity is ambiguous or unavailable.");
            }

            var candidate = matches[0];
            if (Convert.ToHexString(candidate.GetCertHash(HashAlgorithmName.SHA256)) != binding.CaDerSha256)
            {
                throw new CryptographicException("The bound AI Proxy CA digest differs.");
            }

            using var chain = new X509Chain();
            // This is the exact bound self-signed CA. No distribution retrieval at startup.
            chain.ChainPolicy.DisableCertificateDownloads = true;
            chain.ChainPolicy.RevocationMode = X509RevocationMode.NoCheck;
            if (!chain.Build(candidate) || chain.ChainElements.Count != 1)
            {
                throw new CryptographicException("The bound AI Proxy CA is not an admitted Windows trust anchor.");
            }

            return new X509Certificate2(candidate);
        }
        finally
        {
            foreach (var match in certificates)
            {
                match.Dispose();
            }
        }
    }

    private static void VerifySigningChallenge(X509Certificate2 certificate)
    {
        using var privateKey = certificate.GetRSAPrivateKey();
        using var publicKey = certificate.GetRSAPublicKey();
        if (privateKey is null || publicKey is null ||
            !IsNonExportable(privateKey))
        {
            throw new CryptographicException("The AI Proxy CA key cannot be used in its existing custody.");
        }

        byte[] challenge = Encoding.UTF8.GetBytes("ATAP.AceOutpost.AIProxy.Interception.Readiness.v1");
        var nonce = RandomNumberGenerator.GetBytes(32);
        using var input = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
        input.AppendData(challenge);
        input.AppendData(nonce);
        var digest = input.GetHashAndReset();
        var signature = privateKey.SignHash(digest, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
        try
        {
            if (!publicKey.VerifyHash(digest, signature, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1))
            {
                throw new CryptographicException("The retained AI Proxy CA key challenge failed verification.");
            }
        }
        finally
        {
            CryptographicOperations.ZeroMemory(nonce);
            CryptographicOperations.ZeroMemory(digest);
            CryptographicOperations.ZeroMemory(signature);
        }
    }

    private static bool IsNonExportable(RSA key) => key switch
    {
        RSACng cng => cng.Key.ExportPolicy == CngExportPolicies.None,
        RSACryptoServiceProvider csp => !csp.CspKeyContainerInfo.Exportable,
        _ => false,
    };

    private sealed class ProductionResources(ProductCredentials credentials, X509Certificate2 certificate) : IAsyncDisposable
    {
        public async ValueTask DisposeAsync()
        {
            try { await credentials.DisposeAsync().ConfigureAwait(false); }
            finally { certificate.Dispose(); }
        }
    }

    private sealed class ProductCredentials : IAceOutpostProxyClientAuthenticator, IAsyncDisposable
    {
        private static readonly TimeSpan LeaseDuration = TimeSpan.FromMinutes(15);

        private readonly ProxyClientSecret[] bindings;
        private readonly ServiceProvider ownedServices;
        private readonly ISecretsAbstract secrets;
        private readonly SemaphoreSlim mutex = new(1, 1);
        private ClientCredential[]? credentialLease;
        private DateTimeOffset expiresUtc;
        private bool disposed;

        internal ProductCredentials(AceOutpostProxyProductionBinding binding)
        {
            bindings = AceOutpostProxyProductionBinding.ClientLabels
                .Select(label => binding.Clients.Single(entry => entry.Client == label)).ToArray();
            var services = new ServiceCollection();
            services.AddWindowsDpapiBwsReadOnlyAccessTokenSource(new WindowsBwsTokenSourceOptions
            {
                ApplicationId = "AceOutpost",
                VaultGroupingId = "Ace",
                EnabledSlotId = AceOutpostProxyProductionBinding.TokenSlot,
                AllowLegacyPowerShellCliXml = false,
            });
            services.AddSingleton<Microsoft.Extensions.Logging.ILogger<BitwardenSecretsManagerProvider>>(
                Microsoft.Extensions.Logging.Abstractions.NullLogger<BitwardenSecretsManagerProvider>.Instance);
            services.AddSingleton<Microsoft.Extensions.Logging.ILogger<BwsProcessRunner>>(
                Microsoft.Extensions.Logging.Abstractions.NullLogger<BwsProcessRunner>.Instance);
            services.AddBitwardenSecretsManager(new BitwardenSecretsManagerOptions
            {
                ApplicationId = "AceOutpost",
                ProjectName = "Ace",
                VaultGroupingId = "Ace",
                ProjectId = binding.ProjectId.ToString("D"),
                BwsExecutablePath = AceOutpostProxyProductionBinding.BwsPath,
                TrustedBwsSha256 = AceOutpostProxyProductionBinding.BwsSha256,
                TimeoutSeconds = 6,
                ReturnRawValueWhenFieldMissing = false,
                RequiredSecretNames = bindings.Select(entry => entry.SecretName).ToHashSet(StringComparer.Ordinal),
                SecretIdsByName = bindings.ToDictionary(entry => entry.SecretName, entry => entry.SecretId.ToString("D"), StringComparer.Ordinal),
            });
            ownedServices = services.BuildServiceProvider();
            try
            {
                secrets = ownedServices.GetRequiredService<ISecretsAbstract>();
            }
            catch
            {
                ownedServices.Dispose();
                throw;
            }
        }

        internal ValueTask PrimeAsync(string[] statuses, CancellationToken cancellationToken) =>
            RefreshAsync(statuses, cancellationToken);

        public async ValueTask<string?> AuthenticateAsync(string userName, string password, CancellationToken cancellationToken)
        {
            if (userName.Length is 0 or > 512 || password.Length is 0 or > 4096)
            {
                return null;
            }

            await mutex.WaitAsync(cancellationToken).ConfigureAwait(false);
            try
            {
                if (disposed)
                {
                    return null;
                }

                if (credentialLease is null || DateTimeOffset.UtcNow >= expiresUtc)
                {
                    await RefreshAsync(null, cancellationToken).ConfigureAwait(false);
                }

                return FindAuthenticatedClient(credentialLease!, userName, password);
            }
            catch
            {
                return null;
            }
            finally
            {
                mutex.Release();
            }
        }

        private async ValueTask RefreshAsync(string[]? statuses, CancellationToken cancellationToken)
        {
            var refreshed = new List<ClientCredential>(bindings.Length);
            try
            {
                for (var index = 0; index < bindings.Length; index++)
                {
                    try
                    {
                        var binding = bindings[index];
                        var text = await secrets.GetSecretAsync(binding.SecretName, cancellationToken: cancellationToken).ConfigureAwait(false);
                        var value = ClientCredential.Parse(binding.Client, text);
                        refreshed.Add(value);
                        if (refreshed.Take(index).Any(previous =>
                                CryptographicOperations.FixedTimeEquals(previous.UserHash, value.UserHash) &&
                                CryptographicOperations.FixedTimeEquals(previous.PasswordHash, value.PasswordHash)))
                        {
                            throw new CryptographicException("The AI Proxy credential matches more than one client.");
                        }
                        if (statuses is not null)
                        {
                            statuses[index] = "PASS";
                        }
                    }
                    catch
                    {
                        if (statuses is not null)
                        {
                            statuses[index] = "FAIL";
                        }
                        throw;
                    }
                }

                ClearLease(credentialLease);
                credentialLease = refreshed.ToArray();
                expiresUtc = DateTimeOffset.UtcNow.Add(LeaseDuration);
            }
            catch
            {
                ClearLease(refreshed);
                ClearLease(credentialLease);
                credentialLease = null;
                throw;
            }
        }

        private static string? FindAuthenticatedClient(ClientCredential[] credentials, string userName, string password)
        {
            var user = HashUtf8(userName);
            var secret = HashUtf8(password);
            try
            {
                string? matched = null;
                foreach (var auth in credentials)
                {
                    var matches = CryptographicOperations.FixedTimeEquals(auth.UserHash, user) &
                                  CryptographicOperations.FixedTimeEquals(auth.PasswordHash, secret);
                    if (matches)
                    {
                        matched = auth.Label;
                    }
                }

                return matched;
            }
            finally
            {
                CryptographicOperations.ZeroMemory(user);
                CryptographicOperations.ZeroMemory(secret);
            }
        }

        private static void ClearLease(IEnumerable<ClientCredential>? credential)
        {
            if (credential is null)
            {
                return;
            }
            foreach (var entry in credential)
            {
                CryptographicOperations.ZeroMemory(entry.UserHash);
                CryptographicOperations.ZeroMemory(entry.PasswordHash);
            }
        }

        public async ValueTask DisposeAsync()
        {
            await mutex.WaitAsync().ConfigureAwait(false);
            try
            {
                if (disposed)
                {
                    return;
                }

                disposed = true;
                ClearLease(credentialLease);
                credentialLease = null;
                await ownedServices.DisposeAsync().ConfigureAwait(false);
            }
            finally
            {
                mutex.Release();
            }
        }
    }

    private static byte[] HashUtf8(string value)
    {
        var bytes = Encoding.UTF8.GetBytes(value);
        try { return SHA256.HashData(bytes); }
        finally { CryptographicOperations.ZeroMemory(bytes); }
    }

    private sealed record ClientCredential(string Label, byte[] UserHash, byte[] PasswordHash)
    {
        internal static ClientCredential Parse(string label, string? text)
        {
            var boundary = text?.IndexOf(':', StringComparison.Ordinal) ?? -1;
            if (text is null || boundary is <= 0 or > 512 || text.Length - boundary - 1 is <= 0 or > 4096 ||
                text.Any(char.IsControl))
            {
                throw new CryptographicException("The AI Proxy credential does not match the approved format.");
            }

            return new ClientCredential(label, HashUtf8(text[..boundary]), HashUtf8(text[(boundary + 1)..]));
        }
    }
}
