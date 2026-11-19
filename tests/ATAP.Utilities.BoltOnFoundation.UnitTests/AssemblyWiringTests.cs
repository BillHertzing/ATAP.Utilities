using System.Reflection;

using FluentAssertions;

using Xunit;

namespace ATAP.Utilities.BoltOnFoundation.UnitTests;

/// <summary>
/// Placeholder until the contract types exist: proves the project reference to the
/// subject under test is wired, by loading the subject assembly from the test output.
/// </summary>
public class AssemblyWiringTests
{
  [Theory]
  [InlineData("ATAP.Utilities.BoltOnFoundation")]
  [InlineData("ATAP.Utilities.BoltOnFoundation.StringConstants")]
  [InlineData("ATAP.Utilities.BoltOnFoundation.Enumerations")]
  [InlineData("ATAP.Utilities.BoltOnFoundation.Interfaces")]
  [InlineData("ATAP.Utilities.BoltOnFoundation.DefaultConfiguration")]
  public void SubjectAssembly_WhenLoadedByName_IsPresentInTestOutput(string subjectAssemblyName)
  {
    // Arrange
    var name = new AssemblyName(subjectAssemblyName);

    // Act
    Assembly subject = Assembly.Load(name);

    // Assert
    subject.GetName().Name.Should().Be(subjectAssemblyName);
  }
}