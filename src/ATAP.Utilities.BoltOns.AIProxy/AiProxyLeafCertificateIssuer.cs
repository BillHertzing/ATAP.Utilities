using System;
using System.Linq;
using System.Net;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using Titanium.Web.Proxy.Network;

namespace ATAP.Utilities.BoltOns.AIProxy;

/// <summary>
/// Issues the interception site certificates itself, through the proxy library's certificate cache.
/// </summary>
/// <remarks>
/// The library's own Windows engine can only sign with an authority in the running account's personal
/// store. Signing here lets the authority key stay in the machine store, read by the service account
/// through its key ACL. The library keeps issued certificates in memory, so nothing is cached here.
/// If this class throws, the library falls back to its own engine, which cannot use a machine-store
/// authority, so the connection fails rather than receiving some other certificate.
/// </remarks>
internal sealed class AiProxyLeafCertificateIssuer(X509Certificate2 authority) : ICertificateCache
{
    internal static readonly TimeSpan LeafLifetime = TimeSpan.FromDays(30);
    private static readonly TimeSpan ClockSkew = TimeSpan.FromHours(1);
    private const string ServerAuthenticationOid = "1.3.6.1.5.5.7.3.1";
    private const int MaximumCommonNameLength = 64;

    private readonly X509Certificate2 authority = authority ?? throw new ArgumentNullException(nameof(authority));

    public X509Certificate2 LoadCertificate(string subjectName, X509KeyStorageFlags storageFlags)
    {
        // The library passes a file-name-safe form of the host name. Anything that is not a plain
        // DNS name or IPv4 address is refused instead of being certified under a mangled name.
        var kind = string.IsNullOrEmpty(subjectName) || subjectName.Length > 253
            ? UriHostNameType.Unknown
            : Uri.CheckHostName(subjectName);
        if (kind is not (UriHostNameType.Dns or UriHostNameType.IPv4))
        {
            throw new ArgumentException("The AI Proxy cannot issue a certificate for this host name.", nameof(subjectName));
        }

        var now = DateTimeOffset.UtcNow;
        var notAfter = now + LeafLifetime;
        var authorityNotAfter = new DateTimeOffset(authority.NotAfter.ToUniversalTime());
        if (authorityNotAfter < notAfter)
        {
            notAfter = authorityNotAfter;
        }

        var notBefore = now - ClockSkew;
        var authorityNotBefore = new DateTimeOffset(authority.NotBefore.ToUniversalTime());
        if (authorityNotBefore > notBefore)
        {
            notBefore = authorityNotBefore;
        }

        if (notAfter <= now || notBefore > now)
        {
            throw new CryptographicException("The AI Proxy CA is outside its validity period.");
        }

        using var key = RSA.Create(2048);
        var subject = new X500DistinguishedNameBuilder();
        subject.AddCommonName(subjectName.Length <= MaximumCommonNameLength ? subjectName : "AceOutpost interception");
        var request = new CertificateRequest(subject.Build(), key, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);

        var names = new SubjectAlternativeNameBuilder();
        if (kind == UriHostNameType.IPv4 && IPAddress.TryParse(subjectName, out var address) &&
            address.AddressFamily == AddressFamily.InterNetwork)
        {
            names.AddIpAddress(address);
        }
        else
        {
            names.AddDnsName(subjectName);
        }

        request.CertificateExtensions.Add(names.Build());
        request.CertificateExtensions.Add(new X509BasicConstraintsExtension(false, false, 0, true));
        request.CertificateExtensions.Add(new X509KeyUsageExtension(
            X509KeyUsageFlags.DigitalSignature | X509KeyUsageFlags.KeyEncipherment, true));
        request.CertificateExtensions.Add(new X509EnhancedKeyUsageExtension(
            new OidCollection { new Oid(ServerAuthenticationOid) }, false));
        request.CertificateExtensions.Add(new X509SubjectKeyIdentifierExtension(request.PublicKey, false));
        if (authority.Extensions.OfType<X509SubjectKeyIdentifierExtension>().Any())
        {
            request.CertificateExtensions.Add(
                X509AuthorityKeyIdentifierExtension.CreateFromCertificate(authority, true, false));
        }

        var serial = RandomNumberGenerator.GetBytes(16);
        serial[0] = (byte)((serial[0] & 0x7F) | 0x01);

        using var authorityKey = authority.GetRSAPrivateKey()
            ?? throw new CryptographicException("The AI Proxy CA key is not available.");
        using var issued = request.Create(
            authority.SubjectName,
            X509SignatureGenerator.CreateForRSA(authorityKey, RSASignaturePadding.Pkcs1),
            notBefore,
            notAfter,
            serial);
        using var withKey = issued.CopyWithPrivateKey(key);

        // A Windows TLS server cannot use an ephemeral key. Loading from PKCS#12 without PersistKeySet
        // gives a user key that is removed when the certificate is released.
        var password = Convert.ToHexString(RandomNumberGenerator.GetBytes(16));
        var pkcs12 = withKey.Export(X509ContentType.Pkcs12, password);
        try
        {
            return X509CertificateLoader.LoadPkcs12(pkcs12, password, X509KeyStorageFlags.UserKeySet);
        }
        finally
        {
            CryptographicOperations.ZeroMemory(pkcs12);
        }
    }

    // The authority is supplied by admission. The library must never create or replace one.
    public X509Certificate2 LoadRootCertificate(string pathOrName, string password, X509KeyStorageFlags storageFlags) =>
        authority;

    public void SaveRootCertificate(string pathOrName, string password, X509Certificate2 certificate)
    {
    }

    public void SaveCertificate(string subjectName, X509Certificate2 certificate)
    {
    }

    public void Clear()
    {
    }
}
