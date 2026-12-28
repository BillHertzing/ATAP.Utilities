using System;
using System.Collections.Generic;
using System.Data.Common;
using System.IO;
using System.Security.Cryptography;
using System.Threading;
using System.Threading.Tasks;
using ATAP.Utilities.BoltOnFoundation;
using FluentAssertions;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Logging.Abstractions;
using Xunit;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests.Seam;

public sealed class DescriptorCaptureSettingsTests
{
    private static readonly Guid Device = Guid.Parse("10000000-0000-0000-0000-000000000250");

    // The setting of earlier releases may still be in a configuration file. It makes no difference any more.
    [Theory]
    [InlineData(null, true, true)]
    [InlineData("false", true, true)]
    [InlineData("true", true, true)]
    [InlineData("true", false, true)]
    [InlineData("true", true, false)]
    public async Task ConfigureServices_CaptureNeedsDeviceAndOutboxAndAsksConsentLater(string? enabled,
        bool acceptsCurrentTerms, bool hasDevice)
    {
        var descriptor = new AiProxyBoltOnDescriptor();
        var context = new Context(descriptor, hasDevice ? Device : Guid.Empty, enabled, acceptsCurrentTerms);
        var services = new ServiceCollection();
        services.AddSingleton<IBoltOnContext>(context);
        services.AddSingleton<IBoltOnUploadOutbox, UnusedOutbox>();
        services.AddSingleton<IBoltOnHostFileConnectionFactory, UnusedFactory>();
        services.AddSingleton<ILogger<AiProxyAdmissionLifecycle>>(NullLogger<AiProxyAdmissionLifecycle>.Instance);
        descriptor.ConfigureServices(services);
        await using var provider = services.BuildServiceProvider();

        var lifecycle = (AiProxyAdmissionLifecycle)provider.GetRequiredService<IBoltOnLifecycle>();

        lifecycle.IsCaptureAvailable.Should().Be(hasDevice);
        context.ConsentChecks.Should().Be(0, "consent is asked while traffic runs, not once at composition");
    }

    [Fact]
    public void Assembly_DoesNotReadTheOldSettingAndShipsOnlyTheNewTerms()
    {
        var assembly = typeof(AiProxyBoltOnDescriptor).Assembly;
        var bytes = File.ReadAllBytes(assembly.Location);

        bytes.AsSpan().IndexOf(System.Text.Encoding.Unicode.GetBytes("CaptureEnabled")).Should().Be(-1);
        bytes.AsSpan().IndexOf(System.Text.Encoding.UTF8.GetBytes("CaptureEnabled")).Should().Be(-1);
        assembly.GetManifestResourceNames().Should()
            .ContainSingle(name => name.Contains("AIProxy.capture.", StringComparison.Ordinal))
            .Which.Should().EndWith("capture.v3.md");
    }

    [Fact]
    public void ConsentDeclaration_HashesThePackagedTerms()
    {
        var descriptor = new AiProxyBoltOnDescriptor();
        var declaration = Assert.Single(descriptor.Consents);
        var terms = File.ReadAllBytes(Path.Combine(AppContext.BaseDirectory, declaration.TermsPackagePath));

        declaration.ConsentId.Should().Be("capture");
        declaration.Version.Should().Be("AIProxyCapture.v3");
        declaration.TermsPackagePath.Should().Be("consents/capture.AIProxyCapture.v3.md");
        declaration.TermsSha256.Should().Be(Convert.ToHexString(SHA256.HashData(terms)));
    }

    [Fact]
    public async Task ConfigureServices_LeavesCaptureOffWhenCoreHasNoOutbox()
    {
        var descriptor = new AiProxyBoltOnDescriptor();
        var services = new ServiceCollection();
        services.AddSingleton<IBoltOnContext>(new Context(descriptor, Device, "true", true));
        services.AddSingleton<IBoltOnHostFileConnectionFactory, UnusedFactory>();
        services.AddSingleton<ILogger<AiProxyAdmissionLifecycle>>(NullLogger<AiProxyAdmissionLifecycle>.Instance);
        descriptor.ConfigureServices(services);
        await using var provider = services.BuildServiceProvider();

        var lifecycle = (AiProxyAdmissionLifecycle)provider.GetRequiredService<IBoltOnLifecycle>();

        lifecycle.IsCaptureAvailable.Should().BeFalse();
    }

    private sealed class Context(AiProxyBoltOnDescriptor descriptor, Guid device, string? enabled,
        bool acceptsCurrentTerms) : IBoltOnContext
    {
        public string ProductCode => descriptor.ProductCode;
        public string Version => descriptor.Version;
        public Guid CatalogProductId => Guid.Parse("78c470a2-663a-45a9-848a-2fc8ffaa9038");
        public string Tier => "Experimental";
        public Guid DeviceInstallationId => device;
        public IConfiguration Configuration { get; } = new Section(new Dictionary<string, string?>(StringComparer.OrdinalIgnoreCase)
        {
            ["CaptureEnabled"] = enabled,
            ["CaptureConsentVersion"] = "AIProxyCapture.v1",
        });
        public string TierServiceName => "AceOutpostServiceExpWhertzing";
        public string TierAccountName => TierServiceName;
        public IConfiguration BoltOnSettings { get; } = new Section(new Dictionary<string, string?> { ["Port"] = "50056" });
        public IBoltOnSecrets Secrets => throw new NotSupportedException("Capture does not read secrets.");
        public IBoltOnConsents Consents { get; } = new Consent(acceptsCurrentTerms);
        public int ConsentChecks => ((Consent)Consents).Checks;
    }

    private sealed class Consent(bool accepted) : IBoltOnConsents
    {
        internal int Checks { get; private set; }

        public bool IsAccepted(string consentId)
        {
            consentId.Should().Be("capture");
            Checks++;
            return accepted;
        }
    }

    private sealed class UnusedFactory : IBoltOnHostFileConnectionFactory
    {
        public ValueTask<DbConnection> OpenAsync(CancellationToken cancellationToken) => throw new NotSupportedException();
    }

    private sealed class UnusedOutbox : IBoltOnUploadOutbox
    {
        public ValueTask<BoltOnUploadEnqueueResult> EnqueueAsync(BoltOnUploadBatch batch, CancellationToken cancellationToken) =>
            throw new NotSupportedException();
        public ValueTask<IReadOnlyList<BoltOnUploadStatus>> GetStatusAsync(IReadOnlyList<Guid> keys, CancellationToken token) =>
            throw new NotSupportedException();
        public ValueTask<IReadOnlyList<BoltOnUploadStatus>> ReleaseAsync(IReadOnlyList<Guid> keys, CancellationToken token) =>
            throw new NotSupportedException();
    }

    private sealed class Section(Dictionary<string, string?> values) : IConfiguration
    {
        public string? this[string key]
        {
            get => values.TryGetValue(key, out var value) ? value : null;
            set => values[key] = value;
        }
        public IEnumerable<IConfigurationSection> GetChildren() => [];
        public Microsoft.Extensions.Primitives.IChangeToken GetReloadToken() => throw new NotSupportedException();
        public IConfigurationSection GetSection(string key) => throw new NotSupportedException();
    }
}
