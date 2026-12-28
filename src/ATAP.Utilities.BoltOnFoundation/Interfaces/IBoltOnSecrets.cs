using System;
using System.Threading;
using System.Threading.Tasks;

namespace ATAP.Utilities.BoltOnFoundation;

/// <summary>
/// Reads secrets for one BoltOn. The host owns it and registers one in each BoltOn's container, bound to that BoltOn's
/// declared <see cref="IBoltOnDescriptor.SecretNames"/>. The host picks the secret store from its own configuration, so
/// a BoltOn never knows which store serves it. Added in Interfaces 0.1.2.
/// </summary>
public interface IBoltOnSecrets
{
  /// <summary>Reads the value of one declared secret.</summary>
  /// <param name="secretName">A SecretName this BoltOn declares, compared ordinally.</param>
  /// <param name="cancellationToken">Cancels the read.</param>
  /// <returns>The secret's value. It is never logged by the host.</returns>
  /// <exception cref="ArgumentException"><paramref name="secretName"/> is null, empty or white space.</exception>
  /// <exception cref="InvalidOperationException">
  /// The name is not declared, the secret does not exist, or no store is available. The message names the SecretName
  /// and the reason, never a value.
  /// </exception>
  Task<string> GetSecretAsync(string secretName, CancellationToken cancellationToken = default);
}
