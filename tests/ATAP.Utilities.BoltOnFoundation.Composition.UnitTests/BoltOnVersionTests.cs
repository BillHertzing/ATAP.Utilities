using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using ATAP.Utilities.BoltOnFoundation.Composition;
using FluentAssertions;
using Xunit;

namespace ATAP.Utilities.BoltOnFoundation.Composition.UnitTests;

public sealed class BoltOnVersionTests
{
  [Theory]
  [InlineData("0.1.0")]
  [InlineData("0.1.12")]
  [InlineData("1.0.0-rc.1")]
  [InlineData("0.1.0-alpha-2.x")]
  public void TryParse_Canonical_RoundTrips(string text)
  {
    BoltOnVersion.TryParse(text, out var version).Should().BeTrue();
    version!.ToString().Should().Be(text);
  }

  [Theory]
  [InlineData("")]
  [InlineData("0.1")]
  [InlineData("0.01.0")]
  [InlineData("0.1.0+meta")]
  [InlineData("0.1.0-01")]
  [InlineData("0.1.0-")]
  [InlineData("v0.1.0")]
  [InlineData("0.1.0.0")]
  public void TryParse_NonCanonical_IsRefused(string text) =>
    BoltOnVersion.TryParse(text, out _).Should().BeFalse();

  [Theory]
  [InlineData("0.1.0", "0.1.1", -1)]
  [InlineData("0.1.10", "0.1.9", 1)]
  [InlineData("0.1.0-rc.1", "0.1.0", -1)]
  [InlineData("0.1.0-rc.2", "0.1.0-rc.10", -1)]
  [InlineData("0.1.0-rc", "0.1.0-rc.1", -1)]
  [InlineData("0.1.0-1", "0.1.0-a", -1)]
  [InlineData("0.1.0", "0.1.0", 0)]
  public void CompareTo_FollowsSemVerPrecedence(string left, string right, int sign) =>
    Math.Sign(BoltOnVersion.Parse(left).CompareTo(BoltOnVersion.Parse(right))).Should().Be(sign);

  [Theory]
  [InlineData("[0.1.0,0.2.0)", "0.1.0", true)]
  [InlineData("[0.1.0,0.2.0)", "0.1.99", true)]
  [InlineData("[0.1.0,0.2.0)", "0.2.0", false)]
  [InlineData("[0.1.1,0.2.0)", "0.1.0", false)]
  [InlineData("(0.1.0,0.2.0)", "0.1.0", false)]
  [InlineData("[0.1.1]", "0.1.1", true)]
  [InlineData("[0.1.1]", "0.1.2", false)]
  [InlineData("[0.1.0,)", "9.0.0", true)]
  [InlineData("(,0.2.0)", "0.1.5", true)]
  [InlineData("[0.1.0,0.2.0)", "0.1.5-rc.1", false)]
  [InlineData("[0.1.5-rc.1,0.2.0)", "0.1.5-rc.2", true)]
  [InlineData("[0.1.5-rc.1,0.2.0)", "0.1.6-rc.1", false)]
  public void Range_Contains(string range, string version, bool expected) =>
    BoltOnVersionRange.Parse(range).Contains(BoltOnVersion.Parse(version)).Should().Be(expected);

  [Theory]
  [InlineData("0.1.0")]
  [InlineData("[0.2.0,0.1.0)")]
  [InlineData("[0.1.0,0.1.0)")]
  [InlineData("(0.1.0)")]
  [InlineData("[,0.2.0)")]
  [InlineData("[0.1.0,0.2.0,0.3.0)")]
  [InlineData("[ 0.1.0,0.2.0)")]
  [InlineData("[,]")]
  [InlineData("[0.1.0,]")]
  public void Range_Invalid_IsRefused(string text) =>
    BoltOnVersionRange.TryParse(text, out _).Should().BeFalse();
}