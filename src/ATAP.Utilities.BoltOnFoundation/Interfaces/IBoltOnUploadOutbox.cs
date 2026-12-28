using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;

namespace ATAP.Utilities.BoltOnFoundation;

/// <summary>
/// Hands operational data to the host for upload to Ace Commander. The host owns this service and registers one in
/// every BoltOn's container, bound to that BoltOn's verified product code; a BoltOn must not register it itself.
/// Every call sees only the calling BoltOn's batches.
/// </summary>
/// <remarks>
/// <para>
/// A batch carries no device, product, organization, host or session field: the host supplies the product, and the
/// upload transport proves the device. Refusals and throttling are answered as outcomes, never thrown. Only
/// cancellation, disposal and a host-file I/O fault throw, so a BoltOn may treat an exception as "try again later".
/// </para>
/// <para>
/// A BoltOn deletes its own rows for a batch only when <see cref="GetStatusAsync"/> reports
/// <see cref="BoltOnUploadState.Acknowledged"/>, then calls <see cref="ReleaseAsync"/>.
/// </para>
/// </remarks>
public interface IBoltOnUploadOutbox
{
  /// <summary>
  /// Commits the batch, payload included, to the host's outbox and returns once it is durable. After
  /// <see cref="BoltOnUploadEnqueueOutcome.Accepted"/> or <see cref="BoltOnUploadEnqueueOutcome.Duplicate"/> the host
  /// owns sending it, and the BoltOn may stop, restart or be updated.
  /// </summary>
  /// <param name="batch">The batch to hand over.</param>
  /// <param name="cancellationToken">Cancels the call before the batch is committed.</param>
  /// <returns>The outcome. <see cref="BoltOnUploadEnqueueOutcome.Duplicate"/> means the host already holds this key
  /// with the same payload hash, stream, schema version and row ID; any difference answers
  /// <see cref="BoltOnUploadEnqueueOutcome.Conflict"/>.</returns>
  ValueTask<BoltOnUploadEnqueueResult> EnqueueAsync(BoltOnUploadBatch batch, CancellationToken cancellationToken);

  /// <summary>
  /// Returns the status of this BoltOn's batches, one per key and in the order given. A key the host does not hold
  /// for this BoltOn, or has released, gives <see cref="BoltOnUploadState.NotFound"/>.
  /// </summary>
  /// <param name="idempotencyKeys">The keys to look up.</param>
  /// <param name="cancellationToken">Cancels the call.</param>
  /// <returns>One status per key, in the order given.</returns>
  ValueTask<IReadOnlyList<BoltOnUploadStatus>> GetStatusAsync(IReadOnlyList<Guid> idempotencyKeys,
      CancellationToken cancellationToken);

  /// <summary>
  /// Tells the host the BoltOn has recorded the outcome of these batches, so the host may delete them. Only
  /// <see cref="BoltOnUploadState.Acknowledged"/> and <see cref="BoltOnUploadState.RefusedFinal"/> batches are
  /// released; any other key is left unchanged.
  /// </summary>
  /// <param name="idempotencyKeys">The keys to release.</param>
  /// <param name="cancellationToken">Cancels the call.</param>
  /// <returns>One status per key, in the order given: <see cref="BoltOnUploadState.NotFound"/> for a key that is now
  /// released, otherwise the unchanged status.</returns>
  ValueTask<IReadOnlyList<BoltOnUploadStatus>> ReleaseAsync(IReadOnlyList<Guid> idempotencyKeys,
      CancellationToken cancellationToken);
}

/// <summary>One unit of operational data that a BoltOn hands to the host for upload.</summary>
/// <param name="StreamCode">The upload stream, for example <c>AISupervisorExchange</c>. It must be on the host's
/// allow-list for the calling product.</param>
/// <param name="PayloadSchemaVersion">The payload's own format version, at least 1.</param>
/// <param name="RowId">The ID of the batch's root row, for example the exchange ID. Not the empty GUID.</param>
/// <param name="IdempotencyKey">The upload key, made by the BoltOn and the same on every retry. Not the empty GUID.</param>
/// <param name="Payload">The canonical UTF-8 payload bytes. The host stores and sends them unchanged.</param>
/// <param name="PayloadSha256">The 32-byte SHA-256 of <paramref name="Payload"/>. The host recomputes it and refuses a
/// mismatch.</param>
/// <remarks>Record equality compares the two memory fields by reference, not by content.</remarks>
public sealed record BoltOnUploadBatch(
  string StreamCode,
  int PayloadSchemaVersion,
  Guid RowId,
  Guid IdempotencyKey,
  ReadOnlyMemory<byte> Payload,
  ReadOnlyMemory<byte> PayloadSha256);

/// <summary>The outcome of <see cref="IBoltOnUploadOutbox.EnqueueAsync"/>.</summary>
public enum BoltOnUploadEnqueueOutcome
{
  /// <summary>The batch is committed now.</summary>
  Accepted = 1,

  /// <summary>The host already holds this key with the same payload hash, stream, schema version and row ID. Nothing
  /// was written.</summary>
  Duplicate = 2,

  /// <summary>The key is already held with something different, or by another product. Refused for good.</summary>
  Conflict = 3,

  /// <summary>A host limit is reached. Nothing was written; try again after the suggested delay.</summary>
  Throttled = 4,

  /// <summary>The batch is invalid: for example a stream that is not allowed, a wrong size or a hash mismatch.
  /// Refused for good.</summary>
  Refused = 5,
}

/// <summary>The answer to <see cref="IBoltOnUploadOutbox.EnqueueAsync"/>.</summary>
/// <param name="Outcome">The outcome.</param>
/// <param name="ReasonCode">A short code for <see cref="BoltOnUploadEnqueueOutcome.Conflict"/>,
/// <see cref="BoltOnUploadEnqueueOutcome.Throttled"/> and <see cref="BoltOnUploadEnqueueOutcome.Refused"/>; never
/// payload text.</param>
/// <param name="RetryAfter">For <see cref="BoltOnUploadEnqueueOutcome.Throttled"/>, how long to wait before trying
/// again.</param>
public sealed record BoltOnUploadEnqueueResult(BoltOnUploadEnqueueOutcome Outcome, string? ReasonCode,
  TimeSpan? RetryAfter);

/// <summary>The state of a batch the host holds.</summary>
public enum BoltOnUploadState
{
  /// <summary>Never enqueued by this BoltOn, or already released.</summary>
  NotFound = 0,

  /// <summary>Held and not yet sent.</summary>
  Pending = 1,

  /// <summary>Sent with no answer yet. An answer can be lost; the host resends the same key and bytes.</summary>
  Sent = 2,

  /// <summary>Ace Commander holds a receipt. The BoltOn may delete its rows, then release the batch.</summary>
  Acknowledged = 3,

  /// <summary>Ace Commander will accept it later, for example once the runtime session has arrived. The host resends.</summary>
  RefusedRetryable = 4,

  /// <summary>Ace Commander will never accept it. The host does not resend.</summary>
  RefusedFinal = 5,
}

/// <summary>The status of one batch.</summary>
/// <param name="IdempotencyKey">The batch's key.</param>
/// <param name="State">The batch's state.</param>
/// <param name="AttemptCount">
/// Core's upload reservations for this key. The first reservation counts as one before delivery
/// is known. A retry increases this count while preserving provider attempts in the payload.
/// </param>
/// <param name="LastAttemptAtUtc">When the host most recently reserved this upload for sending.</param>
/// <param name="ReceiptAtUtc">When Ace Commander received it, for <see cref="BoltOnUploadState.Acknowledged"/>.</param>
/// <param name="ReasonCode">The refusal code for the refused states; never payload text.</param>
/// <param name="NextAttemptAtUtc">When the host will next send it, if it is waiting to retry.</param>
public sealed record BoltOnUploadStatus(
  Guid IdempotencyKey,
  BoltOnUploadState State,
  int AttemptCount,
  DateTimeOffset? LastAttemptAtUtc,
  DateTimeOffset? ReceiptAtUtc,
  string? ReasonCode,
  DateTimeOffset? NextAttemptAtUtc);
