using System;
using System.Collections.Generic;
using System.Formats.Asn1;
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
internal sealed class AiProxyLeafCertificateIssuer : ICertificateCache
{
    internal static readonly TimeSpan LeafLifetime = TimeSpan.FromDays(30);
    private static readonly TimeSpan ClockSkew = TimeSpan.FromHours(1);
    private const string ServerAuthenticationOid = "1.3.6.1.5.5.7.3.1";
    private const int MaximumCommonNameLength = 64;

    private readonly X509Certificate2 authority;
    private readonly AiProxyNameConstraints constraints;

    internal AiProxyLeafCertificateIssuer(X509Certificate2 authority)
    {
        this.authority = authority ?? throw new ArgumentNullException(nameof(authority));
        // Read once. A malformed constraint extension refuses the authority rather than being ignored.
        constraints = AiProxyNameConstraints.FromAuthority(authority);
    }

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

        // A leaf outside the authority's name constraints would be refused by every client. Refuse it here,
        // so the connection fails at the proxy with a clear reason instead of at the client.
        if (!constraints.Allows(subjectName, kind))
        {
            throw new ArgumentException("The AI Proxy CA's name constraints exclude this host name.", nameof(subjectName));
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

/// <summary>
/// The DNS and IP address subtrees of an authority's RFC 5280 name constraints extension (2.5.29.30),
/// applied to the one name each interception leaf carries.
/// </summary>
/// <remarks>
/// DNS: a constraint with a leading dot matches subdomains only; without one it matches the name and its
/// subdomains. Comparison is ASCII case-insensitive. IP: the leaf is IPv4 only, so only 8-octet (IPv4 address
/// and mask) subtrees apply; IPv6 subtrees can never match it. Other name forms do not constrain a DNS or IP name.
/// </remarks>
internal sealed class AiProxyNameConstraints
{
    private const string NameConstraintsOid = "2.5.29.30";
    private static readonly Asn1Tag PermittedTag = new(TagClass.ContextSpecific, 0, true);
    private static readonly Asn1Tag ExcludedTag = new(TagClass.ContextSpecific, 1, true);
    private static readonly Asn1Tag DnsNameTag = new(TagClass.ContextSpecific, 2);
    private static readonly Asn1Tag IpAddressTag = new(TagClass.ContextSpecific, 7);

    internal static readonly AiProxyNameConstraints None = new([], [], [], []);

    private readonly string[] permittedDns;
    private readonly string[] excludedDns;
    private readonly byte[][] permittedIp;
    private readonly byte[][] excludedIp;

    private AiProxyNameConstraints(string[] permittedDns, string[] excludedDns, byte[][] permittedIp, byte[][] excludedIp)
    {
        this.permittedDns = permittedDns;
        this.excludedDns = excludedDns;
        this.permittedIp = permittedIp;
        this.excludedIp = excludedIp;
    }

    internal static AiProxyNameConstraints FromAuthority(X509Certificate2 authority)
    {
        var extensions = authority.Extensions.Where(extension => extension.Oid?.Value == NameConstraintsOid).ToArray();
        return extensions.Length switch
        {
            0 => None,
            1 => Parse(extensions[0].RawData),
            _ => throw new CryptographicException("The AI Proxy CA carries more than one name constraints extension."),
        };
    }

    internal static AiProxyNameConstraints Parse(ReadOnlyMemory<byte> encoded)
    {
        var permittedDns = new List<string>();
        var excludedDns = new List<string>();
        var permittedIp = new List<byte[]>();
        var excludedIp = new List<byte[]>();
        try
        {
            var reader = new AsnReader(encoded, AsnEncodingRules.DER);
            var sequence = reader.ReadSequence();
            reader.ThrowIfNotEmpty();
            if (sequence.HasData && sequence.PeekTag().HasSameClassAndValue(PermittedTag))
            {
                ReadSubtrees(sequence.ReadSequence(PermittedTag), permittedDns, permittedIp);
            }

            if (sequence.HasData && sequence.PeekTag().HasSameClassAndValue(ExcludedTag))
            {
                ReadSubtrees(sequence.ReadSequence(ExcludedTag), excludedDns, excludedIp);
            }

            sequence.ThrowIfNotEmpty();
        }
        catch (AsnContentException exception)
        {
            throw new CryptographicException("The AI Proxy CA's name constraints extension is malformed.", exception);
        }

        return new AiProxyNameConstraints(permittedDns.ToArray(), excludedDns.ToArray(), permittedIp.ToArray(), excludedIp.ToArray());
    }

    internal bool Allows(string name, UriHostNameType kind)
    {
        if (kind == UriHostNameType.IPv4)
        {
            if (!IPAddress.TryParse(name, out var address) || address.AddressFamily != AddressFamily.InterNetwork)
            {
                return false;
            }

            var octets = address.GetAddressBytes();
            return !excludedIp.Any(subtree => IpMatches(octets, subtree)) &&
                   (permittedIp.Length == 0 || permittedIp.Any(subtree => IpMatches(octets, subtree)));
        }

        if (kind != UriHostNameType.Dns)
        {
            return false;
        }

        var host = name.TrimEnd('.');
        return !excludedDns.Any(subtree => DnsMatches(host, subtree)) &&
               (permittedDns.Length == 0 || permittedDns.Any(subtree => DnsMatches(host, subtree)));
    }

    private static void ReadSubtrees(AsnReader subtrees, List<string> dns, List<byte[]> ip)
    {
        while (subtrees.HasData)
        {
            var subtree = subtrees.ReadSequence();
            var tag = subtree.PeekTag();
            if (tag.HasSameClassAndValue(DnsNameTag))
            {
                var value = subtree.ReadCharacterString(UniversalTagNumber.IA5String, DnsNameTag);
                if (value.Length == 0 || value.Length > 253)
                {
                    throw new AsnContentException("A DNS name constraint is empty or too long.");
                }

                dns.Add(value);
            }
            else if (tag.HasSameClassAndValue(IpAddressTag))
            {
                var value = subtree.ReadOctetString(IpAddressTag);
                if (value.Length is not (8 or 32))
                {
                    throw new AsnContentException("An IP address name constraint is not an address and mask.");
                }

                ip.Add(value);
            }
            else
            {
                // Another name form (directory name, e-mail, URI): it cannot constrain a DNS or IP name.
                subtree.ReadEncodedValue();
            }

            // minimum [0] and maximum [1] are not used by RFC 5280 profiles; skip them if present.
            while (subtree.HasData)
            {
                subtree.ReadEncodedValue();
            }
        }
    }

    private static bool DnsMatches(string host, string constraint)
    {
        if (constraint.StartsWith('.'))
        {
            return host.Length > constraint.Length && host.EndsWith(constraint, StringComparison.OrdinalIgnoreCase);
        }

        return host.Equals(constraint, StringComparison.OrdinalIgnoreCase) ||
               (host.Length > constraint.Length + 1 && host.EndsWith("." + constraint, StringComparison.OrdinalIgnoreCase));
    }

    private static bool IpMatches(byte[] octets, byte[] subtree)
    {
        if (subtree.Length != octets.Length * 2)
        {
            return false;
        }

        for (var index = 0; index < octets.Length; index++)
        {
            var mask = subtree[octets.Length + index];
            if ((octets[index] & mask) != (subtree[index] & mask))
            {
                return false;
            }
        }

        return true;
    }
}
