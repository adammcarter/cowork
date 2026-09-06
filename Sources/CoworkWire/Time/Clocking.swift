import Foundation

/// The time the daemon reads and the time it waits on.
///
/// Both, because they are two different questions: how long ago a transcript
/// ended, and how long until the retirement watch looks again. A test's adopter
/// answers both from one dial, so a fortnight passes in a millisecond and the
/// suite stays fast enough to run on every commit.
public protocol Clocking: Sendable {
  /// The wall time, for judging how old something is.
  var now: Date { get async }
  /// Waits for this long. A wait already paid returns at once.
  func sleep(for duration: Duration) async
}
