import CoworkConfig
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
    case keptLastGood((any ConfigurationDescribing)?, because: String)
  }

  private let reading: any ConfigurationReading
  private var held: (any ConfigurationDescribing)?

  public init(reading: any ConfigurationReading) {
    self.reading = reading
  }

  /// The first read, at startup. A daemon with nothing good to hand out has
  /// nothing to serve, so this one is allowed to fail and stop it.
  public func establish() async throws(ConfigurationFault) {
    held = try await reading.read()
  }

  /// Afresh, for one attaching session.
  public func reread() async -> Read {
    do {
      let fresh = try await reading.read()
      held = fresh
      return .loaded(fresh)
    } catch {
      // Nothing good has ever been held — the daemon refuses to start without
      // one — so the nil case is unreachable in the daemon. It is written as an
      // answer rather than a crash because forcing it here would turn a
      // situation nobody has met into the one thing a daemon may never do.
      return .keptLastGood(held, because: error.description)
    }
  }

  /// What is being handed out now, for anything that needs it outside a
  /// session's attach.
  public var current: (any ConfigurationDescribing)? {
    held
  }
}
