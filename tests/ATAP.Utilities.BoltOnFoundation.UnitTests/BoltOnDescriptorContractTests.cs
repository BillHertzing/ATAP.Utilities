using System;
using System.Collections.Generic;
using System.Linq;

using FluentAssertions;

using Microsoft.Extensions.DependencyInjection;

using Xunit;

namespace ATAP.Utilities.BoltOnFoundation.UnitTests;

/// <summary>
/// Pins <see cref="IBoltOnDescriptor"/> as of Interfaces 0.1.2. 0.1.2 removes <c>RequiredHostContractVersion</c>
/// (Installer plan C-07a, design section 15.5) and adds the declared <c>SecretNames</c> (C-10, D36) as a default member,
/// so a BoltOn that does not declare any declares none and a descriptor built against 0.1.1 still loads. 0.1.2 also adds
/// the declared <c>Consents</c> (BoltOn consent note, 2026-12-02) as a default member, on the same rule.
/// </summary>
public class BoltOnDescriptorContractTests
{
  [Fact]
  public void Properties_AreProductCodeVersionSecretNamesAndConsents()
  {
    // Act
    var properties = typeof(IBoltOnDescriptor).GetProperties()
      .Select(static property => (property.Name, property.PropertyType)).ToArray();

    // Assert
    properties.Should().BeEquivalentTo(new (string Name, Type Type)[]
    {
      ("ProductCode", typeof(string)),
      ("Version", typeof(string)),
      ("SecretNames", typeof(IReadOnlyCollection<string>)),
      ("Consents", typeof(IReadOnlyList<BoltOnConsentDeclaration>)),
    });
  }

  [Fact]
  public void Methods_AreConfigureServicesOnly()
  {
    // Act
    var methods = typeof(IBoltOnDescriptor).GetMethods().Where(static method => !method.IsSpecialName).ToArray();

    // Assert
    methods.Should().ContainSingle();
    methods[0].Name.Should().Be(nameof(IBoltOnDescriptor.ConfigureServices));
    methods[0].GetParameters().Select(static parameter => parameter.ParameterType)
      .Should().Equal(typeof(IServiceCollection));
  }

  [Fact]
  public void RequiredHostContractVersion_IsRemoved()
  {
    // Act
    var member = typeof(IBoltOnDescriptor).GetMember("RequiredHostContractVersion");

    // Assert
    member.Should().BeEmpty();
  }

  [Fact]
  public void SecretNames_DefaultsToNone_WhenADescriptorDoesNotDeclareAny()
  {
    // Arrange
    IBoltOnDescriptor descriptor = new UndeclaringDescriptor();

    // Act
    var names = descriptor.SecretNames;

    // Assert
    names.Should().NotBeNull().And.BeEmpty();
  }

  [Fact]
  public void SecretNames_ReturnsTheDeclaration_WhenADescriptorDeclaresNames()
  {
    // Arrange
    IBoltOnDescriptor descriptor = new DeclaringDescriptor();

    // Act
    var names = descriptor.SecretNames;

    // Assert
    names.Should().Equal("Example.ApiKey");
  }

  [Fact]
  public void Consents_DefaultsToNone_WhenADescriptorDoesNotDeclareAny()
  {
    // Arrange
    IBoltOnDescriptor descriptor = new UndeclaringDescriptor();

    // Act
    var consents = descriptor.Consents;

    // Assert
    consents.Should().NotBeNull().And.BeEmpty();
  }

  [Fact]
  public void Consents_ReturnsTheDeclaration_WhenADescriptorDeclaresConsents()
  {
    // Arrange
    IBoltOnDescriptor descriptor = new DeclaringDescriptor();

    // Act
    var consents = descriptor.Consents;

    // Assert
    consents.Should().Equal(new BoltOnConsentDeclaration("capture", "v1", new string('A', 64), "consents/capture.v1.md"));
  }

  private sealed class UndeclaringDescriptor : IBoltOnDescriptor
  {
    public string ProductCode => "atap-example.undeclaring";

    public string Version => "0.1.0";

    public void ConfigureServices(IServiceCollection services) { }
  }

  private sealed class DeclaringDescriptor : IBoltOnDescriptor
  {
    public string ProductCode => "atap-example.declaring";

    public string Version => "0.1.0";

    public IReadOnlyCollection<string> SecretNames { get; } = ["Example.ApiKey"];

    public IReadOnlyList<BoltOnConsentDeclaration> Consents { get; } =
      [new("capture", "v1", new string('A', 64), "consents/capture.v1.md")];

    public void ConfigureServices(IServiceCollection services) { }
  }
}
