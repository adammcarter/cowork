import CoworkContract
import Foundation

// @use-case:daemon.configuration.an-attached-session-is-told-its-file-has-changed#noticed-once
/// Whether the file on disk has changed since this session attached, asked of
/// the daemon for each answer that carries it; and the session's one notice of
/// it, said the first time it is seen and never again.
actor ConfigurationNotice {
  private let daemon: any DaemonCalling
  private var noticed = false
  private var said = false

  init(daemon: any DaemonCalling) {
    self.daemon = daemon
  }

  /// True when the file has changed and the new one loads. A daemon that
  /// cannot answer, or answers anything else, is silence: nothing is claimed.
  func isStale() async -> Bool {
    guard let answer = try? await daemon.call(.configurationStanding(request: UUID().uuidString)),
          case .configurationStanding(.stale) = answer else { return false }
    noticed = true
    return true
  }

  /// The session's notice, the first time a stale answer was seen.
  func unsaid() -> [SessionDiagnostic] {
    guard noticed, !said else { return [] }
    said = true
    return [.configurationChanged]
  }
}

// @use-case:end daemon.configuration.an-attached-session-is-told-its-file-has-changed#noticed-once
