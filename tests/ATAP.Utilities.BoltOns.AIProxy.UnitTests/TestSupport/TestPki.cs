using System;
using System.Collections.Generic;
using System.Formats.Asn1;
using System.Net;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests.TestSupport;

/// <summary>
/// In-memory roots and interception CAs shaped like the Foundation chain (0.1.6): a self-signed root that directly
/// issues a pathLen-0 interception CA with excluded name constraints. No certificate store is opened.
/// </summary>
internal static class TestPki
{
    /// <summary>The excluded DNS subtrees of Foundation Interception CA R2-UTAT022 (4DE54C86), read on UTAT022 2026-12-02.</summary>
    internal static readonly string[] FoundationExcludedDns = ["utat01", "utat022", "atap-pki", "localhost", ".lan", ".home.arpa"];

    /// <summary>The excluded IP subtrees of the same CA, as address/prefix pairs.</summary>
    internal static readonly (string Address, int Prefix)[] FoundationExcludedIp =
    [
        ("10.0.0.0", 8), ("172.16.0.0", 12), ("192.168.0.0", 16), ("127.0.0.0", 8), ("169.254.0.0", 16),
        ("fc00::", 7), ("fe80::", 10), ("::1", 128),
    ];

    internal static X509Certificate2 CreateRoot(string name = "CN=AI Proxy synthetic test root")
    {
        using var key = RSA.Create(2048);
        var request = new CertificateRequest(name, key, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
        request.CertificateExtensions.Add(new X509BasicConstraintsExtension(true, false, 0, true));
        request.CertificateExtensions.Add(new X509KeyUsageExtension(X509KeyUsageFlags.KeyCertSign | X509KeyUsageFlags.CrlSign, true));
        request.CertificateExtensions.Add(new X509SubjectKeyIdentifierExtension(request.PublicKey, false));
        return request.CreateSelfSigned(DateTimeOffset.UtcNow.AddDays(-2), DateTimeOffset.UtcNow.AddYears(5));
    }

    /// <summary>A CA issued by <paramref name="issuer"/>, carrying its private key, optionally with name constraints.</summary>
    internal static X509Certificate2 CreateSubordinate(
        X509Certificate2 issuer,
        byte[]? nameConstraints = null,
        string name = "CN=AI Proxy synthetic test interception CA",
        bool pathLengthZero = true,
        RSA? subjectKey = null,
        DateTimeOffset? notBefore = null,
        DateTimeOffset? notAfter = null)
    {
        // A supplied key models a same-key renewal: a new certificate, serial and thumbprint over the same SPKI.
        using var ownedKey = subjectKey is null ? RSA.Create(2048) : null;
        var key = subjectKey ?? ownedKey!;
        var request = new CertificateRequest(name, key, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
        request.CertificateExtensions.Add(new X509BasicConstraintsExtension(true, pathLengthZero, 0, true));
        request.CertificateExtensions.Add(new X509KeyUsageExtension(X509KeyUsageFlags.KeyCertSign | X509KeyUsageFlags.CrlSign, true));
        request.CertificateExtensions.Add(new X509SubjectKeyIdentifierExtension(request.PublicKey, false));
        request.CertificateExtensions.Add(X509AuthorityKeyIdentifierExtension.CreateFromCertificate(issuer, true, false));
        if (nameConstraints is not null)
        {
            request.CertificateExtensions.Add(new X509Extension("2.5.29.30", nameConstraints, true));
        }

        var serial = RandomNumberGenerator.GetBytes(16);
        serial[0] = (byte)((serial[0] & 0x7F) | 0x01);
        using var issuerKey = issuer.GetRSAPrivateKey() ?? throw new InvalidOperationException("The test issuer has no key.");
        using var issued = request.Create(issuer.SubjectName, X509SignatureGenerator.CreateForRSA(issuerKey, RSASignaturePadding.Pkcs1),
            notBefore ?? DateTimeOffset.UtcNow.AddDays(-1), notAfter ?? DateTimeOffset.UtcNow.AddYears(1), serial);
        return issued.CopyWithPrivateKey(key);
    }

    internal static byte[] FoundationNameConstraints() => EncodeNameConstraints([], [], FoundationExcludedDns, FoundationExcludedIp);

    /// <summary>DER NameConstraints with dNSName and iPAddress subtrees.</summary>
    internal static byte[] EncodeNameConstraints(
        IReadOnlyList<string> permittedDns,
        IReadOnlyList<(string Address, int Prefix)> permittedIp,
        IReadOnlyList<string> excludedDns,
        IReadOnlyList<(string Address, int Prefix)> excludedIp)
    {
        var writer = new AsnWriter(AsnEncodingRules.DER);
        using (writer.PushSequence())
        {
            WriteSubtrees(writer, new Asn1Tag(TagClass.ContextSpecific, 0, true), permittedDns, permittedIp);
            WriteSubtrees(writer, new Asn1Tag(TagClass.ContextSpecific, 1, true), excludedDns, excludedIp);
        }

        return writer.Encode();
    }

    private static void WriteSubtrees(AsnWriter writer, Asn1Tag tag, IReadOnlyList<string> dns, IReadOnlyList<(string Address, int Prefix)> ip)
    {
        if (dns.Count == 0 && ip.Count == 0)
        {
            return;
        }

        using (writer.PushSequence(tag))
        {
            foreach (var name in dns)
            {
                using (writer.PushSequence())
                {
                    writer.WriteCharacterString(UniversalTagNumber.IA5String, name, new Asn1Tag(TagClass.ContextSpecific, 2));
                }
            }

            foreach (var (address, prefix) in ip)
            {
                var octets = IPAddress.Parse(address).GetAddressBytes();
                var mask = new byte[octets.Length];
                for (var bit = 0; bit < prefix; bit++)
                {
                    mask[bit / 8] |= (byte)(0x80 >> (bit % 8));
                }

                var value = new byte[octets.Length * 2];
                octets.CopyTo(value, 0);
                mask.CopyTo(value, octets.Length);
                using (writer.PushSequence())
                {
                    writer.WriteOctetString(value, new Asn1Tag(TagClass.ContextSpecific, 7));
                }
            }
        }
    }

    internal static string DerSha256(X509Certificate2 certificate) =>
        Convert.ToHexString(certificate.GetCertHash(HashAlgorithmName.SHA256));
}
