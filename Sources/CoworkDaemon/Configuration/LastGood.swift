import CoworkConfig
import CoworkContract
import CoworkFailures
import CoworkTransport

/// THE LAST CONFIGURATION THAT LOADED.
///
/// A file being edited is not a reason to take a daemon down, and it is not a
/// reason to replace a snapshot six sessions are running under either. A daemon
/// that swapped its snapshot for a broken file, or died of one, would take
/// every attached session's backends away over an edit somebody is halfway
/// through typing. So the daemon holds the last one that loaded and hands that
/// out when today's will not — saying so, by name, on the connection that
/// asked.
public actor LastGood {
  /// What a session gets, and whether it is today's file.
  public enum Read: Sendable {
    case loaded(any ConfigurationDescribing)
    case keptLastGood((any ConfigurationDescribing)?, because: ConfigurationFault)
  }

  // @use-case:backends.capabilities.a-reader-refused-row-still-gets-its-row#refusal-worded
  /// Where the snapshot in force stands against the file on disk, and the
  /// reader's refusal, by its word, when today's file will not load.
  public struct Standing: Sendable {
    public let state: SnapshotOnDisk
    public let reason: String?
  }

  private let reading: any ConfigurationReading
  /// Where the reader's own sentence goes: the daemon log, never a client.
  private let failures: any FailureReporting
  private var held: (any ConfigurationDescribing)?
  /// The digest of the bytes the held snapshot was read from.
  private var heldDigest: String?
  /// Why the most recent read failed, cleared the moment one succeeds.
  private var refusal: ConfigurationFault?

  public init(
    reading: any ConfigurationReading,
    failures: any FailureReporting = StandardErrorFailures(),
  ) {
    self.reading = reading
    self.failures = failures
  }

  /// WHETHER THE FILE STILL HOLDS THE BYTES THIS SNAPSHOT WAS READ FROM.
  ///
  /// Content, not bookkeeping: a file rewritten with identical bytes reads as
  /// unchanged. A file that cannot be read to compare reads as unknown, and a
  /// snapshot read from bytes nobody digested reads as unknown too — neither is
  /// `unchanged`, because a check that was not made is not a passing check.
  ///
  /// Reading this never reloads. The server detects and says; replacing a
  /// snapshot six sessions are running under is a different decision, taken when
  /// a session attaches and nowhere else.
  public func stillOnDisk() async -> Standing {
    let reason = refusal?.word.text
    guard let heldDigest else { return Standing(state: .unknown, reason: reason) }
    guard let current = await reading.digest() else {
      return Standing(state: .unknown, reason: reason)
    }
    return Standing(state: current == heldDigest ? .unchanged : .changed, reason: reason)
  }

  /// The first read, at startup. A daemon with nothing good to hand out has
  /// nothing to serve, so this one is allowed to fail and stop it.
  public func establish() async throws(ConfigurationFault) {
    held = try await reading.read()
    heldDigest = await reading.digest()
    refusal = nil
  }

  /// Afresh, for one attaching session.
  public func reread() async -> Read {
    do {
      let fresh = try await reading.read()
      held = fresh
      heldDigest = await reading.digest()
      refusal = nil
      return .loaded(fresh)
    } catch {
      refusal = error
      await failures.report(error)
      // Nothing good has ever been held — the daemon refuses to start without
      // one — so the nil case is unreachable in the daemon. It is written as an
      // answer rather than a crash because forcing it here would turn a
      // situation nobody has met into the one thing a daemon may never do.
      return .keptLastGood(held, because: error)
    }
  }

  // @use-case:end backends.capabilities.a-reader-refused-row-still-gets-its-row#refusal-worded

  // @use-case:daemon.configuration.an-attached-session-is-told-its-file-has-changed#fingerprinted
  /// Afresh, for one attaching session, with the digest of the bytes that
  /// session is built from: the held snapshot's when today's will not load.
  ///
  /// Digested BEFORE the read. An edit landing between the two then reads as
  /// changed on the session's next answer — a reconnect it did not need —
  /// rather than as unchanged under a session built from the older file.
  public func rereadFingerprinted() async -> (read: Read, fingerprint: String?) {
    let before = await reading.digest()
    let read = await reread()
    switch read {
    case .loaded: return (read, before)
    case .keptLastGood: return (read, heldDigest)
    }
  }

  // @use-case:end daemon.configuration.an-attached-session-is-told-its-file-has-changed#fingerprinted

  /// What is being handed out now, for anything that needs it outside a
  /// session's attach.
  public var current: (any ConfigurationDescribing)? {
    held
  }
}
