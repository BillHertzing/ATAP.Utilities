using System;
using System.Collections.Generic;
using ATAP.Utilities.BoltOnFoundation;
using FluentAssertions;
using Microsoft.Extensions.Configuration;
using Xunit;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests.Seam;

/// <summary>The descriptor reads the capture gate from IBoltOnContext (Interfaces 0.1.1, Core 0.1.27).</summary>
public sealed class DescriptorCaptureSettingsTests
{
    private static readonly Guid Device = Guid.Parse("10000000-0000-0000-0000-000000000250");

    [Fact]
    public void NoContext_LeavesCaptureOff() =>
        AiProxyBoltOnDescriptor.CaptureSettings(null).IsActive.Should().BeFalse();

    [Theory]
    [InlineData(null, null, "CaptureDisabled")]
    [InlineData("true", null, "ConsentVersionMismatch")]
    [InlineData("True", "AIProxyCapture.v1", null)]
    [InlineData("yes", "AIProxyCapture.v1", "CaptureDisabled")]
    [InlineData("false", "AIProxyCapture.v1", "CaptureDisabled")]
    [InlineData("true", "AIProxyCapture.v2", "ConsentVersionMismatch")]
    public void Context_ConfigurationDecidesTheGate(string? enabled, string? consent, string? reason)
    {
        var settings = AiProxyBoltOnDescriptor.CaptureSettings(new Context(Device, enabled, consent));

        settings.InactiveReason.Should().Be(reason);
        settings.DeviceInstallationId.Should().Be(Device);
    }

    private sealed class Context(Guid device, string? enabled, string? consent) : IBoltOnContext
    {
        public string ProductCode => "atap-foundation.ai-proxy";
        public string Version => "0.1.5";
        public Guid CatalogProductId => Guid.Empty;
        public string Tier => "Experimental";
        public Guid DeviceInstallationId => device;

        public IConfiguration Configuration { get; } = new Section(new Dictionary<string, string?>(StringComparer.OrdinalIgnoreCase)
        {
            [AiProxyCaptureSettings.EnabledKey] = enabled,
            [AiProxyCaptureSettings.ConsentVersionKey] = consent,
        });
    }

    // A hand-written section: the test project references only Configuration.Abstractions.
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
