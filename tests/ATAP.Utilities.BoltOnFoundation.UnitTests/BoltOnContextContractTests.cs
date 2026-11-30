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
/// 0.1.1 members are unchanged, so a BoltOn built against 0.1.1 still binds.
/// </summary>
public class BoltOnContextContractTests
{
  [Fact]
  public void Members_AreThe011MembersPlusTheThreeTierMembers()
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

  /// <summary>Tier settings are names and this BoltOn's settings only; the host never hands a BoltOn a secret.</summary>
  [Fact]
  public void Members_CarryNoSecretOrPasswordMember()
  {
    // Arrange
    string[] forbidden = ["Password", "Secret", "Credential", "Token", "Key"];

    // Act
    var names = typeof(IBoltOnContext).GetProperties().Select(static property => property.Name).ToArray();

    // Assert
    names.Should().NotContain(name => forbidden.Any(f => name.Contains(f, StringComparison.Ordinal)));
  }
}
