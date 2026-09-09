import CoworkConfig
import CoworkTransport
import CoworkWorkers

/// Makes the launcher one session's work runs through.
///
/// A launcher is fixed to a configuration and to a set of credentials, and
/// neither of those belongs to the daemon: the configuration is whatever
/// today's file says at the moment THIS session attached, and the credentials
/// are the file beside that configuration plus the shell THIS session came
/// from. A launcher held for the daemon's life would freeze both, which is the
/// failure the daemon exists to end.
public protocol LauncherMaking: Sendable {
  func launcher(
    for configuration: any ConfigurationDescribing, credentials: any Credentials,
  ) async -> any Launching
}
