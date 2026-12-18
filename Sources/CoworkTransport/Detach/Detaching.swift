/// Everything that makes the daemon outlive whoever started it.
///
/// The daemon is started by whichever shim happened to look first, and without
/// this it inherits that shim's session, controlling terminal and working
/// directory. Closing that one terminal would then hang up the cowork serving
/// every session on the machine and take all of their workers with it, and
/// holding a directory open would keep a worktree from being removed under it.
public protocol Detaching: Sendable {
  /// A session of its own, so the terminal that started the daemon cannot kill
  /// it. Answers the session the process is in afterwards.
  func takeOwnSession() async throws(DetachRefusal) -> Int32
  /// Leaves the directory it was started in for one nothing will remove. The
  /// daemon's own working directory means nothing here: every session states
  /// its own. Answers where it is now.
  func leaveStartingDirectory() async -> String
  /// Writes which process is serving, where anything can read it. It is how a
  /// person — or a test — addresses THIS daemon rather than every cowork on the
  /// machine, which killing by program name cannot do without reaching somebody
  /// else's session.
  func recordServingProcess(at path: String) async throws(DetachRefusal) -> Int32
  /// Takes the note back, but only while it still names this process: a
  /// note that names another — a successor's, or one never written by this
  /// daemon — is left exactly as it is, and a note already gone is no fault.
  /// Called while the lock is still held, so no successor can be writing.
  func withdrawServingProcess(at path: String) async
}

public extension Detaching {
  /// The three, in the one order that is safe.
  ///
  /// The session first, because until it has one a closed terminal takes the
  /// daemon and everything it holds. Then the directory. The note saying who is
  /// serving comes last, because it is only true once the other two are done.
  func detach(recordingServingProcessAt path: String) async throws(DetachRefusal) -> Detachment {
    let session = try await takeOwnSession()
    let directory = await leaveStartingDirectory()
    let process = try await recordServingProcess(at: path)
    return Detachment(session: session, workingDirectory: directory, servingProcess: process)
  }
}
