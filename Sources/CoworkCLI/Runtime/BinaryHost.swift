/// Whether this process may reach the user's own cowork: the `~/.cowork` an
/// unnamed path resolves to, the daemon behind its socket, and the records it
/// keeps. Only the executable's `main` says yes. Anything else that runs a
/// verb, a test above all, is refused before it resolves a path or opens a
/// socket, so no test can start a real session or read the user's home.
public enum BinaryHost {
  /// Set by `Cowork.main` for the length of one invocation, and by nothing else.
  @TaskLocal public static var isLive = false

  /// Throws unless the executable's `main` is running this verb.
  static func requireLive() throws(BinaryFailure) {
    guard isLive else {
      throw BinaryFailure(
        message: "cowork: refused: only the cowork executable reaches a daemon or ~/.cowork",
        status: 70,
      )
    }
  }
}
