using System;
using System.Linq;
using System.Reflection;

using FluentAssertions;

using Microsoft.Extensions.Configuration;

using Xunit;

namespace ATAP.Utilities.BoltOnFoundation.UnitTests;

/// <summary>
/// Pins <see cref="IBoltOnContext"/> as of Interfaces 0.1.2. The host implements it and every BoltOn reads it, so its
/// members are a binary contract. 0.1.2 adds the tier members of Installer plan D18 (draft 8, design section 15.4); the
/// 0.1.1 members are unchanged, so a BoltOn built against 0.1.1 still binds. 0.1.2 also adds the secrets reader (C-10)
/// and the consents (BoltOn consent note, 2026-12-02).
/// </summary>
public class BoltOnContextContractTests
{
  [Fact]
  public void Members_AreThe011MembersPlusThe012Members()
  {
    // Arrange
    (string Name, Type Type)[] expected =
    [
      // 0.1.1, unchanged.
      ("ProductCode", typeof(string)),
      ("Version", typeof(string)),
      ("CatalogProductId", typeof(Guid)),
      ("Tier", typeof(string)),
      ("DeviceInstallationId", typeof(Guid)),
      ("Configuration", typeof(IConfiguration)),
      // 0.1.2 additions (D18).
      ("TierServiceName", typeof(string)),
      ("TierAccountName", typeof(string)),
      ("BoltOnSettings", typeof(IConfiguration)),
      // 0.1.2 addition (D36, C-10).
      ("Secrets", typeof(IBoltOnSecrets)),
      // 0.1.2 addition (BoltOn consent note, 2026-12-02).
      ("Consents", typeof(IBoltOnConsents)),
    ];

    // Act
    var properties = typeof(IBoltOnContext).GetProperties()
      .Select(static property => (property.Name, property.PropertyType)).ToArray();

    // Assert
    properties.Should().BeEquivalentTo(expected);
  }

  [Fact]
  public void Members_AreReadOnlyProperties_WithNoMethodsBesideTheirGetters()
  {
    // Arrange
    var type = typeof(IBoltOnContext);

    // Act
    var setters = type.GetProperties().Where(static property => property.CanWrite).Select(static property => property.Name);
    var otherMethods = type.GetMethods().Where(static method => !method.IsSpecialName).Select(static method => method.Name);

    // Assert
    setters.Should().BeEmpty();
    otherMethods.Should().BeEmpty();
  }

  /// <summary>
  /// No context member carries a secret value: tier settings are names and this BoltOn's settings only, and secrets are
  /// read only through <see cref="IBoltOnSecrets"/>, which serves declared names on request.
  /// </summary>
  [Fact]
  public void Members_CarryNoSecretValue_SecretsComeOnlyThroughIBoltOnSecrets()
  {
    // Arrange
    string[] forbidden = ["Password", "Secret", "Credential", "Token", "Key"];

    // Act
    var properties = typeof(IBoltOnContext).GetProperties();
    var secretLike = properties.Where(property => forbidden.Any(f => property.Name.Contains(f, StringComparison.Ordinal)))
      .ToArray();

    // Assert
    secretLike.Should().ContainSingle()
      .Which.Should().Match<PropertyInfo>(static property =>
        property.Name == nameof(IBoltOnContext.Secrets) && property.PropertyType == typeof(IBoltOnSecrets));
  }

  [Fact]
  public void Secrets_ReadsOneDeclaredNameAsynchronously_AndHasNoOtherMember()
  {
    // Act
    var type = typeof(IBoltOnSecrets);
    var methods = type.GetMethods();

    // Assert
    type.GetProperties().Should().BeEmpty();
    methods.Should().ContainSingle();
    methods[0].Name.Should().Be(nameof(IBoltOnSecrets.GetSecretAsync));
    methods[0].ReturnType.Should().Be(typeof(System.Threading.Tasks.Task<string>));
    methods[0].GetParameters().Select(static parameter => parameter.ParameterType)
      .Should().Equal(typeof(string), typeof(System.Threading.CancellationToken));
  }

  [Fact]
  public void Consents_AsksAboutOneDeclaredConsentId_AndHasNoOtherMember()
  {
    // Act
    var type = typeof(IBoltOnConsents);
    var methods = type.GetMethods();

    // Assert
    type.GetProperties().Should().BeEmpty();
    methods.Should().ContainSingle();
    methods[0].Name.Should().Be(nameof(IBoltOnConsents.IsAccepted));
    methods[0].ReturnType.Should().Be(typeof(bool));
    methods[0].GetParameters().Select(static parameter => parameter.ParameterType).Should().Equal(typeof(string));
  }
}